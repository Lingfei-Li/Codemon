import XCTest

@testable import Codemon

final class MonitorTests: XCTestCase {
  let start = Date(timeIntervalSince1970: 1000)
  func snapshot(_ markers: [String], _ p: Provider = .codex) -> Snapshot {
    Snapshot(sessions: [
      Session(provider: p, key: "id", title: "session", running: markers.isEmpty, markers: markers)
    ])
  }
  func testContextAlarmThresholdAndRearming() {
    func session(_ fraction: Double?, running: Bool = true) -> Session {
      Session(provider: .codex, key: "id", title: "Test", running: running, markers: [], contextFraction: fraction)
    }
    XCTAssertEqual(ContextAlarm.exceedingCount([session(0.8), session(0.9), session(nil), session(0.9, running: false)], threshold: 80), 2)
    XCTAssertEqual(ContextAlarm.exceedingCount([session(0.8)], threshold: 90), 0)
    var alarm = ContextAlarm()
    XCTAssertTrue(alarm.update([session(0.79)], threshold: 80).isEmpty)
    XCTAssertEqual(alarm.update([session(0.80)], threshold: 80).count, 1)
    XCTAssertTrue(alarm.update([session(0.95)], threshold: 80).isEmpty)
    XCTAssertTrue(alarm.update([session(nil)], threshold: 80).isEmpty)
    XCTAssertTrue(alarm.update([session(0.95)], threshold: 80).isEmpty)
    XCTAssertTrue(alarm.update([session(0.7)], threshold: 80).isEmpty)
    XCTAssertTrue(alarm.update([session(0.9, running: false)], threshold: 80).isEmpty)
    XCTAssertEqual(alarm.update([session(0.9)], threshold: 80).count, 1)
  }

  func testContextTokenReading() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let data = #"{"payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":800},"total_token_usage":{"total_tokens":9999},"model_context_window":1000}}}"# + "\n" + #"{"payload":{"type":"token_count","info":null}}"#
    try data.write(to: file, atomically: true, encoding: .utf8)
    XCTAssertEqual(Scanner.contextFraction(at: file), 0.8)
  }

  func testReminderAndRestart() throws {
    var ledger = Ledger()
    XCTAssertTrue(ledger.update(snapshot([]), at: start).isEmpty)
    let new = ledger.update(snapshot(["a"]), at: start)
    XCTAssertEqual(new.map(\.reminder), [false])
    XCTAssertTrue(ledger.update(snapshot(["a"]), at: start.addingTimeInterval(299)).isEmpty)
    ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
    XCTAssertEqual(
      ledger.update(snapshot(["a"]), at: start.addingTimeInterval(300)).map(\.reminder), [true])
    XCTAssertTrue(ledger.update(snapshot(["a"]), at: start.addingTimeInterval(601)).isEmpty)
  }
  func testReceiptsAndLocalDismissal() {
    var ledger = Ledger()
    XCTAssertTrue(ledger.update(snapshot(["a"]), at: start).isEmpty)
    XCTAssertEqual(ledger.unread.count, 1)
    ledger.unread.removeAll()
    XCTAssertEqual(ledger.update(snapshot(["a", "b"]), at: start).map(\.reply.marker), ["b"])
    XCTAssertTrue(ledger.update(snapshot([]), at: start.addingTimeInterval(301)).isEmpty)
    XCTAssertTrue(ledger.unread.isEmpty)
  }
  func testLocalCompletions() {
    for p in [Provider.gravity, .claude] {
      var ledger = Ledger()
      _ = ledger.update(snapshot(["old"], p), at: start)
      XCTAssertTrue(ledger.unread.isEmpty)
      _ = ledger.update(snapshot([], p), at: start)
      XCTAssertTrue(ledger.update(snapshot(["old"], p), at: start).isEmpty)
      _ = ledger.update(snapshot(["next"], p), at: start)
      _ = ledger.update(snapshot(["last"], p), at: start)
      XCTAssertEqual(ledger.unread.map(\.marker), ["next", "last"])
    }
  }
  func testUnavailableSource() {
    var ledger = Ledger()
    _ = ledger.update(snapshot(["a"]), at: start)
    _ = ledger.update(Snapshot(errors: [.codex: "offline"]), at: start.addingTimeInterval(301))
    XCTAssertEqual(ledger.unread.count, 1)
    XCTAssertFalse(ledger.unread[0].reminded)
    XCTAssertEqual(
      ledger.update(snapshot(["a"]), at: start.addingTimeInterval(302)).map(\.reminder), [true])
  }
  func testClaudeTranscript() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent(".claude/projects/test")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(UUID().uuidString + ".jsonl")
    let input = #"{"type":"user"}"# + "\n"
    try input.write(to: file, atomically: true, encoding: .utf8)
    let scanner = Codemon.Scanner(home: root)
    XCTAssertEqual(try scanner.claude().first?.running, true)
    let reply =
      #"{"type":"assistant","uuid":"reply","message":{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":"private"},{"type":"text","text":"Ready."}]}}"#
    let titles = """
      {"type":"ai-title","aiTitle":"First title"}
      {"type":"custom-title","customTitle":"My session"}
      {"type":"ai-title","aiTitle":"Later title"}
      """
    try (titles + "\n" + input + reply).write(to: file, atomically: true, encoding: .utf8)
    XCTAssertEqual(try scanner.claude().first?.preview, "Ready.")
    XCTAssertEqual(try scanner.claude().first?.title, "My session")
    XCTAssertEqual(try scanner.claude().first?.markers, ["reply"])
    XCTAssertEqual(try scanner.claude().first?.running, false)
  }

  func testBannersIdentifyAgentAndSession() {
    for (provider, agent) in [
      (Provider.codex, "Codex"), (.gravity, "Antigravity"), (.claude, "Claude Code"),
    ] {
      let session = Session(
        provider: provider, key: "123456789", title: "  Fix\n layout ", running: false, markers: [])
      for reminder in [true, false] {
        let banner = session.notification(reminder: reminder)
        XCTAssertEqual(banner.title, agent + (reminder ? " · Unread for 5 min" : " · New reply"))
        XCTAssertEqual(banner.body, "Fix layout")
        XCTAssertEqual(banner.threadIdentifier, session.id)
      }
    }
  }

  func testUntitledBanner() {
    let session = Session(
      provider: .codex, key: "123456789", title: " ", running: false, markers: [])
    XCTAssertEqual(session.notification(reminder: true).body, "Session 12345678")
  }
}
