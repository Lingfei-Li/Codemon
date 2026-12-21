import Foundation

enum Mini {
  static let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/bin/mini-run")
  static var installed: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }

  // Only transfer status metadata. Send a fixed command without interpolating session data.
  static let command = """
    cd "$HOME/.codex" && /usr/bin/sqlite3 -batch -bail -readonly state_5.sqlite <<'SQL'
    ATTACH DATABASE 'file:thread_history_1.sqlite?mode=ro' AS history;
    PRAGMA query_only=ON;
    WITH threads_to_check AS (
      SELECT id, coalesce(nullif(trim(name),''),nullif(title,first_user_message),'') AS label,
        CASE WHEN rollout_path LIKE '%.jsonl' THEN substr(rollout_path,-42,36) ELSE id END AS history_id,
        CASE WHEN first_unread_turn='' THEN coalesce(last_published_turn,revision) ELSE first_unread_turn END AS first_id, last_published_turn AS last_id
      FROM threads LEFT JOIN thread_read_receipts ON thread_id=id
      WHERE archived=0 AND source NOT LIKE '%subagent%' AND agent_role IS NULL
    ), active AS (
      SELECT DISTINCT thread_id FROM history.thread_turns WHERE status='inProgress'
    ), candidates AS (
      SELECT *, (id IN active OR history_id IN active) AS running FROM threads_to_check
    )
    SELECT json_group_array(json_object('key',id,'title',label,'running',running,
      'first',first_id,'markers',(
        SELECT json_group_array(turn_id) FROM history.thread_turns
        WHERE thread_id=history_id AND status='completed' AND rollout_ordinal BETWEEN
        (SELECT rollout_ordinal FROM history.thread_turns WHERE thread_id=history_id AND turn_id=first_id)
        AND (SELECT rollout_ordinal FROM history.thread_turns WHERE thread_id=history_id AND turn_id=last_id)
      )))
    FROM candidates WHERE running OR length(first_id)>0;
    SQL
    """

  struct Row: Decodable {
    let key, title: String
    let running: Int
    let first: String?
    let markers: [String]
  }

  static func parse(_ data: Data) throws -> [Session] {
    let rows = try JSONDecoder().decode([Row].self, from: data)
    return rows.map { row in
      let fallback = row.first.flatMap { $0.isEmpty ? nil : [$0] } ?? []
      return Session(
        provider: .mini, key: row.key, title: row.title, running: row.running != 0,
        markers: row.markers.isEmpty ? fallback : row.markers)
    }
  }

  static func scan() throws -> [Session] {
    let task = Process()
    let pipe = Pipe()
    task.executableURL = helper
    task.arguments = [command]
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    try task.run()
    DispatchQueue.global().asyncAfter(deadline: .now() + 14) {
      if task.isRunning { task.terminate() }
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    return try parse(data)
  }
}
