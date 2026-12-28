import Foundation
import SQLite3

private enum ReadFailure: Error { case missing, database, format }

private final class DB {
  private var db: OpaquePointer?
  init(_ url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else { throw ReadFailure.missing }
    let immutable =
      !FileManager.default.fileExists(atPath: url.path + "-wal")
      && !FileManager.default.fileExists(atPath: url.path + "-shm")
    let path = url.absoluteString + (immutable ? "?immutable=1" : "")
    guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
    else {
      sqlite3_close(db)
      db = nil
      throw ReadFailure.database
    }
    sqlite3_busy_timeout(db, 500)
  }
  deinit { sqlite3_close(db) }
  func rows(_ sql: String, _ args: [String] = []) throws -> [[String]] {
    var s: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw ReadFailure.database }
    defer { sqlite3_finalize(s) }
    for (i, arg) in args.enumerated() {
      sqlite3_bind_text(
        s, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
    var result = [[String]]()
    while true {
      switch sqlite3_step(s) {
      case SQLITE_ROW:
        result.append(
          (0..<sqlite3_column_count(s)).map {
            sqlite3_column_text(s, $0).map { String(cString: $0) } ?? ""
          })
      case SQLITE_DONE: return result
      default: throw ReadFailure.database
      }
    }
  }
}

enum CodexQuestion {
  // Look for a direct question at the end of a reply. Ignore code, quotations,
  // and questions the reply immediately goes on to answer.
  static func endsWithQuestion(_ reply: String?) -> Bool {
    guard let reply else { return false }
    var inCodeBlock = false
    var lastLine: String?
    for line in reply.split(separator: "\n") {
      let clean = line.trimmingCharacters(in: .whitespaces)
      if clean.hasPrefix("```") || clean.hasPrefix("~~~") {
        inCodeBlock.toggle()
        continue
      }
      guard !inCodeBlock, !clean.isEmpty, !clean.hasPrefix(">") else { continue }
      lastLine = clean
    }
    guard let lastLine else { return false }
    let text = lastLine.trimmingCharacters(in: CharacterSet(charactersIn: "#*-_ "))
    return text.range(
      of: #"(?:^|[.!?:]\s+)[*_]*(?:what|which|where|when|who|why|how|can|could|should|would|do|does|did|will|may|is|are|have|has)\b[^?]*[?？]$"#,
      options: [.regularExpression, .caseInsensitive]
    ) != nil
  }
}

struct LimitHistory: Codable, Equatable {
  var loginModified: Date? = nil
  private var samples: [String: [AgentLimit]] = [:]

  // A provider can round the same reset to adjacent seconds.
  private static let resetTolerance: TimeInterval = 2

  mutating func update(_ limits: [AgentLimit], backfill: [AgentLimit] = []) -> [AgentLimit] {
    samples = samples.filter { id, _ in limits.contains { $0.id == id } }
    return limits.map { limit in
      if !backfill.isEmpty, let observed = limit.observed {
        // Replay in chronological order so refills and real window changes
        // still discard older readings. Preserve saved samples outside log tails.
        let history = (samples[limit.id] ?? []) + backfill.filter { $0.id == limit.id }
        let byTime = Dictionary(history.compactMap { sample -> (Date, AgentLimit)? in
          guard let date = sample.observed, date < observed else { return nil }
          return (date, sample)
        }, uniquingKeysWith: { _, newer in newer })
        samples[limit.id] = nil
        for sample in byTime.sorted(by: { $0.key < $1.key }).map(\.value) {
          _ = record(sample)
        }
      }
      return record(limit)
    }
  }

  private mutating func record(_ limit: AgentLimit) -> AgentLimit {
    guard let observed = limit.observed, let reset = limit.reset,
      let duration = limit.windowDuration, observed < reset,
      reset.timeIntervalSince(observed) <= duration + Self.resetTolerance else {
      samples[limit.id] = nil
      return limit
    }
    var recent = samples[limit.id] ?? []
    if let last = recent.last, let previous = last.observed, let priorReset = last.reset {
      // A refill can happen even when the provider keeps the same reset date.
      if last.provider != limit.provider || abs(priorReset.timeIntervalSince(reset)) > Self.resetTolerance || last.windowDuration != duration
        || limit.remaining > last.remaining || observed < previous {
        recent.removeAll()
      } else if observed == previous {
        recent.removeLast()
      }
    }
    // Keep both ends of each flat stretch. At integer precision this bounds
    // each window to at most 202 observations, including week-long windows.
    if recent.count >= 2, recent.last?.remaining == limit.remaining,
      recent[recent.count - 2].remaining == limit.remaining {
      recent.removeLast()
    }
    recent.append(limit)
    samples[limit.id] = recent

    guard let first = recent.first, let start = first.observed, limit.remaining > 0 else { return limit }
    let elapsed = observed.timeIntervalSince(start)
    let spent = first.remaining - limit.remaining
    let weekly = duration >= 7 * 86400
    let short: TimeInterval = weekly ? 86400 : 1800
    let medium: TimeInterval = weekly ? 3 * 86400 : 7200
    // Require two distinct drops. A single burst followed by a flat line
    // is insufficient evidence of a sustained pace.
    guard elapsed >= (weekly ? 6 * 3600 : 600), spent >= 2,
      recent.contains(where: { $0.remaining < first.remaining && $0.remaining > limit.remaining })
    else { return limit }

    let overall = Double(spent) / elapsed
    func rate(over period: TimeInterval) -> Double {
      let cutoff = observed.addingTimeInterval(-period)
      guard elapsed > period,
        let index = recent.firstIndex(where: { ($0.observed ?? .distantPast) >= cutoff }),
        let date = recent[index].observed else { return overall }
      let anchor = recent[index]
      // Flat stretches may straddle the cutoff after compression.
      let flat = index > 0 && recent[index - 1].remaining == anchor.remaining
      let span = flat ? period : observed.timeIntervalSince(date)
      guard span >= period / 2 else { return overall }
      return min(2 * overall, Double(anchor.remaining - limit.remaining) / span)
    }
    let pace = 0.6 * overall + 0.3 * rate(over: medium) + 0.1 * rate(over: short)
    let exhaustion = observed.addingTimeInterval(Double(limit.remaining) / pace)
    var result = limit
    if exhaustion < reset {
      result.projectedExhaustion = exhaustion
    } else {
      result.resetsBeforeExhaustion = true
    }
    return result
  }
}

final class Scanner {
  let home: URL
  private let persistLimitHistory: Bool
  init(home: URL = FileManager.default.homeDirectoryForCurrentUser, persistLimitHistory: Bool = false) {
    self.home = home
    self.persistLimitHistory = persistLimitHistory
    if persistLimitHistory {
      gravityHistory = Self.loadHistory("gravityLimitHistory")
    }
  }
  private static func loadHistory(_ key: String) -> LimitHistory {
    guard let data = UserDefaults.standard.data(forKey: key),
      let history = try? JSONDecoder().decode(LimitHistory.self, from: data) else { return LimitHistory() }
    return history
  }

  private func saveHistory(_ history: LimitHistory, key: String) {
    guard persistLimitHistory, let data = try? JSONEncoder().encode(history) else { return }
    UserDefaults.standard.set(data, forKey: key)
  }

  // Only the serial scan worker accesses this cache.
  private var gravityCache: (versions: [[String]], sessions: [Session])?
  private var spendRollouts = [URL: CodexSessionSpend]()
  private var transcripts = [URL: (Date, Session)]()
  private let fm = FileManager.default
  private var limitCheck = Date.distantPast
  private var limitCache = [AgentLimit]()

  private var codexHistory = LimitHistory()
  private var authModified: Date?
  private var accountID: String?
  private var accountSince = Date.distantPast

  private struct Login: Decodable {
    struct Tokens: Decodable { let account_id: String? }
    let tokens: Tokens?
  }

  func codexLimits() -> [AgentLimit] {
    let auth = home.appendingPathComponent(".codex/auth.json")
    let modified = try? auth.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    if modified != authModified {
      let id = (try? JSONDecoder().decode(Login.self, from: Data(contentsOf: auth)))?.tokens?.account_id
      if id != accountID || id == nil {
        // Only restore across launches when the same login file is still present.
        let saved = persistLimitHistory && authModified == nil && id != nil
          ? Self.loadHistory("codexLimitHistory") : LimitHistory()
        codexHistory = saved.loginModified == modified ? saved : LimitHistory()
        codexHistory.loginModified = modified
        saveHistory(codexHistory, key: "codexLimitHistory")
        limitCache = []
        // A restored login file can carry an old modification date.
        accountSince = max(limitCheck, modified ?? Date())
        limitCheck = .distantPast
        accountID = id
      }
      authModified = modified
      codexHistory.loginModified = modified
    }
    guard Date().timeIntervalSince(limitCheck) >= 60 else { return limitCache }
    // On startup, use the same bounded log tails to recover the current login's
    // history. Subsequent polls only need the newest event.
    let recoverHistory = limitCheck == .distantPast && accountID != nil
    var backfill = [AgentLimit]()
    limitCheck = Date()
    limitCache = []
    var newest = Date.distantPast
    let root = home.appendingPathComponent(".codex/sessions")
    guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return [] }
    let files = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "jsonl" }
      .sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
    let timestampFormatter = ISO8601DateFormatter()
    let rateLimitsKey = Data(#""rate_limits""#.utf8)
    for file in files.prefix(30) {
      // Rollouts are append-only. Older files cannot improve on this event.
      if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
        modified < (recoverHistory ? accountSince : max(newest, accountSince)) { break }
      guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
      defer { try? handle.close() }
      guard let size = try? handle.seekToEnd(), (try? handle.seek(toOffset: size > 1_048_576 ? size - 1_048_576 : 0)) != nil,
        let data = try? handle.readToEnd() else { continue }
      for line in data.split(separator: 10).reversed() {
        guard line.range(of: rateLimitsKey) != nil,
          let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
          let payload = event["payload"] as? [String: Any],
          let limits = payload["rate_limits"] as? [String: Any] else { continue }
        let observed = (event["timestamp"] as? String).flatMap { ISO8601DateFormatter.fractional.date(from: $0) ?? timestampFormatter.date(from: $0) }
        guard let observed, observed <= limitCheck else { continue }
        if observed < accountSince || (!recoverHistory && observed <= newest) { break }
        let result: [AgentLimit] = ["primary", "secondary"].compactMap { key in
          guard let bucket = limits[key] as? [String: Any], let used = bucket["used_percent"] as? Double,
            used.isFinite, let minutes = bucket["window_minutes"] as? Int, minutes > 0 else { return nil }
          let window = minutes == 10080 ? "Weekly" : minutes % 60 == 0 ? "\(minutes / 60)-hour" : "\(minutes)-minute"
          let reset = (bucket["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
          return AgentLimit(id: key, provider: "Codex", window: window, remaining: Int((100 - min(100, max(0, used))).rounded()), reset: reset, observed: observed, windowDuration: Double(minutes) * 60)
        }
        if !result.isEmpty {
          if observed > newest {
            newest = observed
            limitCache = result
          }
          if !recoverHistory { break }
          backfill.append(contentsOf: result)
        }
      }
    }
    let before = codexHistory
    limitCache = codexHistory.update(limitCache, backfill: backfill)
    if before != codexHistory { saveHistory(codexHistory, key: "codexLimitHistory") }
    return limitCache
  }
  private var gravityHistory = LimitHistory()
  private var gravityLimitCheck = Date.distantPast
  private var gravityLimitCache = [AgentLimit]()

  func gravityLimits() -> [AgentLimit] {
    guard Date().timeIntervalSince(gravityLimitCheck) >= 300 else { return gravityLimitCache }
    gravityLimitCheck = Date()
    let executable = home.appendingPathComponent(".local/bin/agy")
    guard fm.isExecutableFile(atPath: executable.path) else { gravityLimitCache = []; return [] }
    let output = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    guard fm.createFile(atPath: output.path, contents: nil), let handle = try? FileHandle(forWritingTo: output) else { return [] }
    defer { try? handle.close(); try? fm.removeItem(at: output) }
    let process = Process()
    process.executableURL = executable
    process.arguments = ["usage", "--json"]
    process.standardOutput = handle
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return gravityLimitCache }
    let deadline = Date().addingTimeInterval(15)
    while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    if process.isRunning { process.terminate(); return gravityLimitCache }
    guard process.terminationStatus == 0, let data = try? Data(contentsOf: output), data.count < 1_000_000,
      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      root["status"] as? String == "SUCCESS",
      let command = root["command"] as? [String: Any], let info = command["data"] as? [String: Any],
      let groups = info["groups"] as? [[String: Any]] else { return gravityLimitCache }
    let now = Date()
    let formatter = ISO8601DateFormatter()
    gravityLimitCache = groups.flatMap { group -> [AgentLimit] in
      guard let name = group["name"] as? String, let buckets = group["buckets"] as? [[String: Any]] else { return [] }
      return buckets.compactMap { bucket in
        guard let id = bucket["id"] as? String, let window = bucket["window"] as? String,
          let fraction = bucket["remaining_fraction"] as? Double, fraction.isFinite, (0...1).contains(fraction) else { return nil }
        let reset = (bucket["reset_time"] as? String).flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter.fractional.date(from: $0) }
        let label = window == "5h" ? "5-hour" : window == "weekly" ? "Weekly" : window
        return AgentLimit(id: "gravity-" + id, provider: "Antigravity · " + name, window: label,
          remaining: Int((fraction * 100).rounded()), reset: reset, observed: now,
          windowDuration: window == "5h" ? 5 * 3600 : window == "weekly" ? 7 * 86400 : nil)
      }
    }
    gravityLimitCache = gravityHistory.update(gravityLimitCache)
    saveHistory(gravityHistory, key: "gravityLimitHistory")
    return gravityLimitCache
  }

  func scan(estimateCosts: Bool = false, quickReply: Bool = false) -> Snapshot {
    var result = Snapshot()
    for p in Provider.allCases {
      do {
        switch p {
        case .mini, .cloud: result.errors[p] = "Connecting…"
        case .codex: result.sessions += try codex(estimateCosts: estimateCosts, quickReply: quickReply)
        case .gravity: result.sessions += try gravity()
        case .claude: result.sessions += try claude()
        }
      } catch ReadFailure.missing { result.errors[p] = "No local data" } catch {
        result.errors[p] = "Read failed"
      }
    }
    return result
  }
  func codex(estimateCosts: Bool = false, quickReply: Bool = false,
    deliverySession: String? = nil, chatIDs: Set<String>? = nil) throws -> [Session] {
    let state = try DB(home.appendingPathComponent(".codex/state_5.sqlite"))
    let history = try DB(home.appendingPathComponent(".codex/thread_history_1.sqlite"))
    let active = Set(
      try history.rows("SELECT DISTINCT thread_id FROM thread_turns WHERE status='inProgress'").map
      { $0[0] })
    let targets = deliverySession.map { Set([$0]) } ?? chatIDs
    let ids = targets?.compactMap { id -> String? in
      guard id.hasPrefix("Codex/"), UUID(uuidString: String(id.dropFirst(6))) != nil else { return nil }
      return String(id.dropFirst(6))
    } ?? []
    if targets != nil && ids.isEmpty { return [] }
    let filter = ids.isEmpty ? "" : " AND id IN (" + Array(repeating: "?", count: ids.count).joined(separator: ",") + ")"
    let rows = try state.rows(
      """
      SELECT id,rollout_path,coalesce(nullif(trim(name),''),nullif(title,first_user_message)),
        CASE WHEN first_unread_turn='' THEN coalesce(last_published_turn,revision) ELSE first_unread_turn END,last_published_turn
      FROM threads LEFT JOIN thread_read_receipts ON thread_id=id
      WHERE archived=0 AND source NOT LIKE '%subagent%' AND agent_role IS NULL
      """ + filter, ids)
    var spendURLs = Set<URL>()
    defer { spendRollouts = spendRollouts.filter { spendURLs.contains($0.key) } }
    return try rows.compactMap { r in
      // A continued thread can have a different history UUID.
      let fileID = String(
        URL(fileURLWithPath: r[1]).deletingPathExtension().lastPathComponent.suffix(36))
      let key = UUID(uuidString: fileID) == nil ? r[0] : fileID
      let running = active.contains(key) || active.contains(r[0])
      // For a submitted reply only, revalidate the exact published turn even if
      // the user has since opened the thread. Never add it to the unread ledger.
      if let targets, !targets.contains("Codex/" + r[0]) { return nil }
      let delivering = quickReply && targets != nil && !r[4].isEmpty
      guard running || !r[3].isEmpty || delivering else { return nil }
      let rollout = URL(fileURLWithPath: r[1])
      var markers = [String]()
      if delivering {
        markers = [r[4]]
      } else if !r[3].isEmpty {
        markers = try history.rows(
          """
          SELECT turn_id FROM thread_turns WHERE thread_id=?1 AND status='completed'
          AND rollout_ordinal BETWEEN (SELECT rollout_ordinal FROM thread_turns WHERE thread_id=?1 AND turn_id=?2)
          AND (SELECT rollout_ordinal FROM thread_turns WHERE thread_id=?1 AND turn_id=?3)
          ORDER BY rollout_ordinal
          """, [key, r[3], r[4]]
        ).map { $0[0] }
        if markers.isEmpty { markers = [r[3]] }
      }
      var estimatedSpend: Decimal?
      if estimateCosts {
        spendURLs.insert(rollout)
        estimatedSpend = spendRollouts[rollout, default: CodexSessionSpend()].read(at: rollout)
      }
      let preview = try? history.rows(
        """
        SELECT substr(json_extract(i.item_json,'$.text'),1,1601),t.turn_id,t.status
        FROM thread_turns t JOIN thread_items i ON i.thread_id=t.thread_id AND i.turn_id=t.turn_id
        WHERE t.thread_id=?1 AND i.item_type='agentMessage'
          AND ((t.turn_id=?2 AND i.item_id=t.final_agent_item_id)
            OR (t.status='inProgress' AND json_extract(i.item_json,'$.phase') IN ('commentary','final_answer')))
        ORDER BY (t.turn_id=?2) DESC,i.rollout_ordinal DESC LIMIT 1
        """, [key, markers.isEmpty ? "" : r[4]]
      ).first
      let excerpt = Session.excerpt(preview?.first)
      var questionMarker: String?
      var directory: String?
      let isQuestion = !running && markers.contains(r[4]) && CodexQuestion.endsWithQuestion(preview?.first)
      let canReply = quickReply && !running && excerpt != nil && markers.last == r[4]
        && preview?[1] == r[4] && preview?[2] == "completed" && UUID(uuidString: r[0]) != nil
      if isQuestion || canReply, let latest = try? history.rows(
          "SELECT turn_id FROM thread_turns WHERE thread_id=?1 ORDER BY rollout_ordinal DESC LIMIT 1",
          [key]
        ).first?.first,
        latest == r[4]
      {
        if isQuestion { questionMarker = latest }
        // Some older databases lack cwd. Keep monitoring those as usual.
        if canReply,
          let cwd = try? state.rows("SELECT cwd FROM threads WHERE id=?1", [r[0]]).first?.first,
          cwd.hasPrefix("/") {
          directory = URL(fileURLWithPath: cwd, isDirectory: true).resolvingSymlinksInPath().path
        }
      }
      return Session(
        provider: .codex, key: r[0], title: r[2], running: running, markers: markers,
        preview: excerpt, navigationKey: r[0],
        contextFraction: running ? Self.contextFraction(at: rollout) : nil,
        estimatedSpendUSD: estimatedSpend, spendIsPartial: spendRollouts[rollout]?.isPartial == true,
        questionMarker: questionMarker, quickReplyDirectory: directory,
        quickReplyMarker: directory == nil ? nil : r[4])
    }
  }
  // Token-count events report the last request, rather than cumulative billed tokens.
  static func contextFraction(at url: URL) -> Double? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let size = try? handle.seekToEnd(),
      (try? handle.seek(toOffset: size > 1_048_576 ? size - 1_048_576 : 0)) != nil,
      let data = try? handle.readToEnd() else { return nil }
    for line in data.split(separator: 10).reversed() {
      guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
        let payload = event["payload"] as? [String: Any], payload["type"] as? String == "token_count",
        let info = payload["info"] as? [String: Any],
        let window = info["model_context_window"] as? Double, window > 0,
        let usage = info["last_token_usage"] as? [String: Any],
        let used = usage["total_tokens"] as? Double, used >= 0 else { continue }
      return used / window
    }
    return nil
  }

  func gravity() throws -> [Session] {
    let db = try DB(home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db"))
    let versions = try db.rows(
      """
      SELECT conversation_id,title,status,not_fully_idle,step_count,last_user_input_step_index,killed,last_modified_time
      FROM conversation_summaries WHERE nesting_depth=0 ORDER BY conversation_id
      """
    )
    if let gravityCache, gravityCache.versions == versions { return gravityCache.sessions }
    // Agent offsets are UTF-8 byte positions within each search chunk.
    let excerpts =
      (try? db.rows(
        """
        WITH messages AS (
          SELECT f.conversation_id, f.chunk_index, f.agent_body,
            json_extract(j.value,'$[0]') AS step,
            json_extract(j.value,'$[1]') AS start,
            lead(json_extract(j.value,'$[1]')) OVER (
              PARTITION BY f.rowid ORDER BY j.key
            ) AS stop
          FROM conversations_fts f, json_each(cast(f.agent_step_byte_offsets AS text)) j
          WHERE length(f.agent_body)>0
        )
        SELECT m.conversation_id, substr(cast(substr(cast(m.agent_body as blob),start+1,
          coalesce(stop,length(cast(m.agent_body as blob)))-start) AS text),1,1601)
        FROM messages m JOIN conversation_summaries c USING(conversation_id)
        WHERE m.step > c.last_user_input_step_index AND c.nesting_depth=0
        ORDER BY m.chunk_index DESC,m.step DESC
        """)) ?? []
    var latest = [String: String]()
    for row in excerpts where latest[row[0]] == nil { latest[row[0]] = Session.excerpt(row[1]) }
    let sessions = versions.map { r in
      let busy = r[6] == "0" && (r[3] == "1" || r[2].hasSuffix("_RUNNING"))
      let done =
        !busy && r[6] == "0" && r[2].hasSuffix("_IDLE") && (Int(r[4]) ?? 0) > (Int(r[5]) ?? 0) + 1
      return Session(
        provider: .gravity, key: r[0], title: r[1], running: busy, markers: done ? [r[4]] : [],
        preview: latest[r[0]])
    }
    gravityCache = (versions, sessions)
    return sessions
  }

  func claude() throws -> [Session] {
    let root = home.appendingPathComponent(".claude/projects")
    guard fm.fileExists(atPath: root.path) else { throw ReadFailure.missing }
    var result = [String: Session]()
    var current = Set<URL>()
    for folder in try fm.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
    where try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
      for file in try fm.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
      where file.pathExtension == "jsonl" {
        let id = file.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: id) != nil else { continue }
        let modified =
          try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
          ?? .distantPast
        current.insert(file)
        if let (date, session) = transcripts[file], date == modified,
          !session.running || modified.timeIntervalSinceNow > -1800
        {
          result[id] = session
          continue
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > 262144 ? size - 262144 : 0)
        let data = try handle.readToEnd() ?? Data()
        var busy = false
        var marker = ""
        var preview: String?
        var generatedTitle: String?
        var customTitle: String?
        for line in data.split(separator: 10).reversed() {
          guard let item = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let type = item["type"] as? String
          else { continue }
          // Titles can precede the latest reply. Read newest first and prefer manual renames.
          if type == "ai-title", generatedTitle == nil {
            generatedTitle = item["aiTitle"] as? String
          }
          if type == "custom-title", customTitle == nil {
            customTitle = item["customTitle"] as? String
          }
          guard marker.isEmpty else { continue }
          let message = item["message"] as? [String: Any]
          if type == "assistant", let reason = message?["stop_reason"] as? String,
            ["end_turn", "stop_sequence", "max_tokens"].contains(reason)
          {
            if let blocks = message?["content"] as? [[String: Any]] {
              preview = Session.excerpt(
                blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                  .joined(separator: "\n"))
            } else {
              preview = Session.excerpt(message?["content"] as? String)
            }
            marker = item["uuid"] as? String ?? item["timestamp"] as? String ?? ""
            continue
          }
          if type == "user" || type == "assistant" { busy = true }
        }
        let session = Session(
          provider: .claude, key: id,
          title: customTitle ?? generatedTitle ?? "",
          running: busy && modified.timeIntervalSinceNow > -1800,
          markers: marker.isEmpty ? [] : [marker], preview: preview)
        transcripts[file] = (modified, session)
        result[id] = session
      }
    }
    transcripts = transcripts.filter { current.contains($0.key) }
    return Array(result.values)
  }
}

private extension ISO8601DateFormatter {
  static let fractional: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()
}

extension Scanner {
  // A desktop queue submission can run alongside other user input. Only return
  // the final answer belonging to our own Codex client message ID.
  func queuedAnswer(session: Session, requestID: String) throws -> String? {
    let history = try DB(home.appendingPathComponent(".codex/thread_history_1.sqlite"))
    let rows = try history.rows(
      """
      SELECT t.status, json_extract(answer.item_json,'$.text')
      FROM thread_turns t JOIN thread_items input
        ON input.thread_id=t.thread_id AND input.turn_id=t.turn_id
        AND input.item_id=t.first_user_item_id
      LEFT JOIN thread_items answer
        ON answer.thread_id=t.thread_id AND answer.turn_id=t.turn_id
        AND answer.item_id=t.final_agent_item_id
      WHERE t.thread_id=?1 AND json_extract(input.item_json,'$.clientId')=?2
      LIMIT 1
      """, [session.key, requestID])
    guard let row = rows.first, row[0] != "inProgress" else { return nil }
    guard row[0] == "completed", !row[1].isEmpty else { throw CodexReplyRunner.Failure.queueUnconfirmed }
    return row[1]
  }
}

extension Scanner {
  func chatOffers(_ ids: Set<String>) throws -> [QuickReplyOffer] {
    guard !ids.isEmpty else { return [] }
    return try codex(quickReply: true, chatIDs: ids).compactMap { row in
      guard let marker = row.quickReplyMarker, let text = row.preview else { return nil }
      return QuickReplyOffer(sessionID: row.id, marker: marker, preview: text, title: row.title)
    }
  }

  func nextOffer(after request: QuickReplyRequest, result: String) throws -> QuickReplyOffer? {
    guard let row = try codex(quickReply: true, deliverySession: request.sessionID).first,
      let marker = row.quickReplyMarker, marker != request.marker, let preview = row.preview,
      preview == Session.excerpt(result) else { return nil }
    let history = try DB(home.appendingPathComponent(".codex/thread_history_1.sqlite"))
    let match = try history.rows(
      """
      SELECT json_extract(input.item_json,'$.clientId'),json_extract(input.item_json,'$.content[0].text')
      FROM thread_turns t JOIN thread_items input
        ON input.thread_id=t.thread_id AND input.turn_id=t.turn_id AND input.item_id=t.first_user_item_id
      WHERE t.thread_id=?1 AND t.turn_id=?2 AND t.status='completed'
        AND ?3=(SELECT turn_id FROM thread_turns WHERE thread_id=?1 AND rollout_ordinal<t.rollout_ordinal
                ORDER BY rollout_ordinal DESC LIMIT 1)
      """, [row.key, marker, request.marker]).first
    guard let match, match[0] == request.id || (match[0].isEmpty &&
      match[1].trimmingCharacters(in: .whitespacesAndNewlines) == request.prompt.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    return QuickReplyOffer(sessionID: row.id, marker: marker, preview: preview, title: row.title)
  }
}

extension Scanner {
  // Only the conversation opened on a paired phone gets a short transcript.
  func chatWindow(_ window: ChatWindow) throws -> ChatWindow {
    var result = window
    result.turns = []
    let id = String(window.sessionID.dropFirst(6))
    guard window.sessionID.hasPrefix("Codex/"), UUID(uuidString: id) != nil else { return result }
    let state = try DB(home.appendingPathComponent(".codex/state_5.sqlite"))
    guard let path = try state.rows("""
      SELECT rollout_path FROM threads WHERE id=? AND archived=0
        AND source NOT LIKE '%subagent%' AND agent_role IS NULL
      """, [id]).first?.first else { return result }
    let fileID = String(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.suffix(36))
    let history = try DB(home.appendingPathComponent(".codex/thread_history_1.sqlite"))
    let rows = try history.rows("""
      SELECT t.turn_id,t.status,substr(json_extract(u.item_json,'$.content[0].text'),1,1601),
        substr(json_extract(a.item_json,'$.text'),1,1601)
      FROM (SELECT * FROM thread_turns WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 6) t
      LEFT JOIN thread_items u ON u.thread_id=t.thread_id AND u.turn_id=t.turn_id AND u.item_id=t.first_user_item_id
      LEFT JOIN thread_items a ON a.thread_id=t.thread_id AND a.turn_id=t.turn_id AND a.item_id=t.final_agent_item_id
      ORDER BY t.rollout_ordinal
      """, [UUID(uuidString: fileID) == nil ? id : fileID])
    result.turns = rows.map {
      ChatTurn(id: $0[0], prompt: QuickReplyEngine.excerpt($0[2], limit: 1200),
        answer: QuickReplyEngine.excerpt($0[3], limit: 1600), running: $0[1] == "inProgress")
    }
    return result
  }
}
