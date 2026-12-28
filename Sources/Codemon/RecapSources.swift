import Foundation

extension Recap {
  static func collect(
    period: RecapPeriod, home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) async -> Input {
    var events = [Event]()
    var missing = [String]()
    let since = Int64(period.previous.timeIntervalSince1970 * 1000)
    let sql = """
      SELECT i.created_at_ms, i.item_id, i.turn_id FROM history.thread_items i
      LEFT JOIN threads t ON i.thread_id=t.id
      WHERE i.item_type='userMessage' AND coalesce(t.thread_source,'user')='user'
      AND i.created_at_ms >= \(since);
      """
    func append(_ row: [String], _ source: Source) {
      guard row.count == 3, let ms = Double(row[0]) else { return }
      events.append(
        Event(
          date: Date(timeIntervalSince1970: ms / 1000), source: source, id: row[1], turn: row[2]))
    }
    do {
      let state = try DB(home.appendingPathComponent(".codex/state_5.sqlite"))
      let history = home.appendingPathComponent(".codex/thread_history_1.sqlite")
      let mode =
        FileManager.default.fileExists(atPath: history.path + "-wal")
        ? "?mode=ro" : "?mode=ro&immutable=1"
      _ = try state.rows("ATTACH DATABASE ?1 AS history", [history.absoluteString + mode])
      for row in try state.rows(sql) { append(row, .local) }
    } catch { missing.append("Local Codex") }
    if Mini.installed {
      do {
        let bytes = try Mini.run(Mini.preamble + "\n" + sql + "\nSQL\n")
        for line in String(decoding: bytes, as: UTF8.self).split(separator: "\n") {
          append(line.components(separatedBy: "|"), .mini)
        }
      } catch { missing.append("Mac mini") }
    }
    do { events += try gravity(home: home) } catch { missing.append("Antigravity") }
    do { events += try claude(home: home, since: period.previous) } catch {
      missing.append("Claude Code")
    }
    do { events += try await cloud(request: Cloud.authenticatedRequest()) } catch {
      missing.append("Codex Cloud")
    }
    var result = input(events, period: period)
    result.unavailable = missing
    return result
  }

  static func cloud(request: Cloud.Request) async throws -> [Event] {
    var result = [Event]()
    var threads = Set<String>()
    var pages = Set<String>()
    var cursor: String?
    repeat {
      let page = try await request(
        .threads,
        Wire.text(1, cursor) + Data([16, 100, 24, 3, 32, 2, 40, 0, 50, 13])
          + Wire.text(1, "codex_cloud"))
      for raw in try page.child(1).fields[1] ?? [] {
        let row = try Wire(raw)
        guard let id = row.string(14), row.string(18) == "codex_cloud",
          (row.string(19) ?? "").isEmpty, threads.insert(id).inserted
        else { continue }
        var next: String?
        var seen = Set<String>()
        repeat {
          let batch = try await request(
            .turns, Wire.text(1, id) + Wire.text(2, next) + Data([24, 100, 32, 2]))
          for bytes in try batch.child(1).fields[1] ?? [] {
            let turn = try Wire(bytes)
            guard let key = turn.string(4), let seconds = turn.integers[7] else { continue }
            result.append(
              Event(
                date: Date(timeIntervalSince1970: Double(seconds)), source: .cloud,
                id: "cloud/" + key, turn: key))
          }
          next = batch.string(2)
          if let next, !seen.insert(next).inserted { throw CloudError.format }
        } while !(next ?? "").isEmpty
      }
      cursor = page.string(2)
      if let cursor, !pages.insert(cursor).inserted { throw CloudError.format }
    } while !(cursor ?? "").isEmpty
    return result
  }

  static func gravity(home: URL) throws -> [Event] {
    var events = [Event]()
    let roots = ["antigravity", "antigravity-cli"].map {
      home.appendingPathComponent(".gemini/" + $0)
    }
    var ids = Set<String>()
    for root in roots {
      let url = root.appendingPathComponent("conversation_summaries.db")
      guard FileManager.default.fileExists(atPath: url.path) else { continue }
      for row in try DB(url).rows(
        "SELECT conversation_id FROM conversation_summaries WHERE nesting_depth=0")
      {
        if UUID(uuidString: row[0]) != nil { ids.insert(row[0]) }
      }
    }
    for id in ids {
      for root in roots {
        let url = root.appendingPathComponent("conversations/" + id + ".db")
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        // Step type 14 is user input. Metadata field 1 contains a protobuf timestamp.
        let db = try DB(url)
        for row in try db.rows("SELECT idx,hex(metadata) FROM steps WHERE step_type=14") {
          let hex = Array(row[1].utf8)
          let bytes = Data(
            stride(from: 0, to: hex.count, by: 2).compactMap {
              UInt8(String(decoding: hex[$0...($0 + 1)], as: UTF8.self), radix: 16)
            })
          guard let seconds = try? Wire(bytes).child(1).integers[1] else { continue }
          events.append(
            Event(
              date: Date(timeIntervalSince1970: Double(seconds)), source: .gravity,
              id: "gravity/" + id + "/" + row[0]))
        }
      }
    }
    return events
  }

  static func claude(home: URL, since: Date) throws -> [Event] {
    let root = home.appendingPathComponent(".claude/projects")
    let fm = FileManager.default
    guard fm.fileExists(atPath: root.path) else { return [] }
    var events = [Event]()
    let timestamp = ISO8601DateFormatter()
    timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let basic = ISO8601DateFormatter()
    let keys: Set<URLResourceKey> = [.contentModificationDateKey]
    for dir in try fm.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
    where try dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
      for file in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))
      where file.pathExtension == "jsonl" {
        if let modified = try file.resourceValues(forKeys: keys).contentModificationDate,
          modified < since
        {
          continue
        }
        for line in try Data(contentsOf: file, options: .mappedIfSafe).split(separator: 10) {
          guard let item = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            item["type"] as? String == "user", item["isSidechain"] as? Bool != true,
            item["isMeta"] as? Bool != true, let key = item["uuid"] as? String,
            let stamp = item["timestamp"] as? String,
            let date = timestamp.date(from: stamp) ?? basic.date(from: stamp),
            let body = (item["message"] as? [String: Any])?["content"],
            body is String
              || (body as? [[String: Any]])?.contains(where: { $0["type"] as? String == "text" })
                == true
          else { continue }
          events.append(Event(date: date, source: .claude, id: "claude/" + key))
        }
      }
    }
    return events
  }
}
