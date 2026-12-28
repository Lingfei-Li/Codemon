import Foundation

enum Mini {
  static let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".local/bin/mini-run")
  static var installed: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }

  // SQLite may lack WAL sidecars when Codex is closed. Recheck on every scan.
  static let preamble = """
    cd "$HOME/.codex" || exit 1
    readonly_db() {
      if [[ -e "$1-wal" || -e "$1-shm" ]]; then
        printf 'file:%s?mode=ro' "$1"
      else
        printf 'file:%s?mode=ro&immutable=1' "$1"
      fi
    }
    history_uri=$(readonly_db thread_history_1.sqlite)
    /usr/bin/sqlite3 -batch -bail -readonly "$(readonly_db state_5.sqlite)" <<SQL
    ATTACH DATABASE '$history_uri' AS history;
    PRAGMA query_only=ON;
    """
  static let command = preamble + "\n" + """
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
      'preview',(
        SELECT substr(json_extract(i.item_json,'$.text'),1,1601)
        FROM history.thread_turns t JOIN history.thread_items i
          ON i.thread_id=t.thread_id AND i.turn_id=t.turn_id
        WHERE t.thread_id=history_id AND i.item_type='agentMessage'
          AND ((t.turn_id=last_id AND i.item_id=t.final_agent_item_id AND length(first_id)>0)
            OR (t.status='inProgress' AND json_extract(i.item_json,'$.phase') IN ('commentary','final_answer')))
        ORDER BY (t.turn_id=last_id) DESC,i.rollout_ordinal DESC LIMIT 1
      ),
      'first',first_id,'last',last_id,'latest',(
        SELECT turn_id FROM history.thread_turns
        WHERE thread_id=history_id ORDER BY rollout_ordinal DESC LIMIT 1
      ),'markers',(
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
    let preview: String?
    let last: String?
    let latest: String?
    let markers: [String]
  }

  static func parse(_ data: Data) throws -> [Session] {
    let rows = try JSONDecoder().decode([Row].self, from: data)
    return rows.map { row in
      let fallback = row.first.flatMap { $0.isEmpty ? nil : [$0] } ?? []
      let markers = row.markers.isEmpty ? fallback : row.markers
      let questionMarker = row.last.flatMap { last in
        row.running == 0 && row.latest == last && markers.contains(last)
          && CodexQuestion.endsWithQuestion(row.preview) ? last : nil
      }
      return Session(
        provider: .mini, key: row.key, title: row.title, running: row.running != 0,
        markers: markers, preview: Session.excerpt(row.preview), questionMarker: questionMarker
      )
    }
  }

  static func scan() throws -> [Session] {
    try parse(run(command))
  }

  static func run(_ command: String) throws -> Data {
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
    return data
  }
}
