import XCTest

@testable import Codemon

final class MiniTests: XCTestCase {
  func testRemoteStatusAndFallback() throws {
    let json = """
      [{"key":"a","title":"First","running":1,"first":null,"markers":[]},
       {"key":"b","title":"Second","preview":"  Build finished.  ","running":0,"first":"turn","markers":[]},
       {"key":"c","title":"Third","running":1,"first":"x","markers":["x","y"]}]
      """
    let sessions = try Mini.parse(Data(json.utf8))
    XCTAssertEqual(sessions[1].preview, "Build finished.")
    XCTAssertEqual(sessions.filter(\.running).count, 2)
    XCTAssertEqual(sessions.flatMap(\.markers), ["turn", "x", "y"])
    XCTAssertTrue(sessions[0].notification(reminder: false).title.contains("Mac mini"))
    XCTAssertThrowsError(try Mini.parse(Data()))
  }

  func testSeparateReceiptsAndReconnect() {
    let now = Date()
    let local = Session(
      provider: .codex, key: "id", title: "Local", running: false, markers: ["reply"])
    let remote = Session(
      provider: .mini, key: "id", title: "Remote", running: false, markers: ["reply"])
    var ledger = Ledger()
    _ = ledger.update(Snapshot(sessions: [local], errors: [.mini: "Connecting"]), at: now)
    XCTAssertTrue(ledger.update(Snapshot(sessions: [local, remote]), at: now).isEmpty)
    XCTAssertEqual(ledger.unread.count, 2)
    XCTAssertTrue(
      ledger.update(Snapshot(errors: [.mini: "Offline"]), at: now.addingTimeInterval(301)).isEmpty)
    XCTAssertEqual(ledger.unread.map(\.session), [remote.id])
    XCTAssertEqual(
      ledger.update(Snapshot(sessions: [remote]), at: now.addingTimeInterval(310)).map(\.reminder),
      [true])
    _ = ledger.update(Snapshot(), at: now.addingTimeInterval(320))
    XCTAssertTrue(ledger.unread.isEmpty)
  }

  func testPreviewIsLocalAndBounded() throws {
    let text = "Private reply"
    let session = Session(
      provider: .mini, key: "abc", title: "Build", running: true, markers: ["m"], preview: text)
    let snapshot = Snapshot(sessions: [session])
    var ledger = Ledger()
    _ = ledger.update(snapshot, at: Date())
    let report = ReportMapper.makeReport(
      deviceID: "a", deviceName: "Mac", snapshot: snapshot, ledger: ledger, usage: nil,
      includeMini: true)
    XCTAssertFalse(String(decoding: try JSONEncoder().encode(report), as: UTF8.self).contains(text))
    XCTAssertFalse(String(decoding: try JSONEncoder().encode(ledger), as: UTF8.self).contains(text))
    XCTAssertEqual(session.notification(reminder: false).body, "Build")
    XCTAssertNil(Session.excerpt("   "))
    XCTAssertEqual(Session.excerpt(String(repeating: "x", count: 2000))?.count, 1601)
  }

  func testRemoteQuestionMatchesOnlyTheLatestUnreadTurn() throws {
    let json = """
      [{"key":"one","title":"One","running":0,"first":"q","last":"q","latest":"q",
        "markers":["q"],"preview":"Which environment should I use?"},
       {"key":"two","title":"Two","running":0,"first":"q","last":"q","latest":"newer",
        "markers":["q"],"preview":"Which environment should I use?"},
       {"key":"three","title":"Three","running":0,"first":null,"last":"q","latest":"q",
        "markers":[],"preview":"Which environment should I use?"}]
      """
    XCTAssertEqual(try Mini.parse(Data(json.utf8)).map(\.questionMarker), ["q", nil, nil])
  }

  func testUnreadQuestionSyncsWithoutItsTextAndClearsWithItsReply() throws {
    let question = "Which environment should I use?"
    let session = Session(
      provider: .codex, key: "thread", title: "Deployment", running: false,
      markers: ["earlier", "question"], preview: question, questionMarker: "question")
    let snapshot = Snapshot(sessions: [session])
    var ledger = Ledger()
    _ = ledger.update(snapshot, at: Date())
    let report = ReportMapper.makeReport(
      deviceID: "mac", deviceName: "Mac", snapshot: snapshot, ledger: ledger, usage: nil,
      includeMini: false)
    let state = SyncState(devices: ["mac": report])
    let encoded = try JSONEncoder().encode(state)
    XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(question))
    let decoded = try JSONDecoder().decode(SyncState.self, from: encoded)
    XCTAssertEqual(decoded.devices["mac"]?.activities.first?.hasUnreadQuestion, true)
    let cleared = decoded.applyingReads(deviceID: "mac", ids: ["Codex/thread/question"])
    XCTAssertEqual(cleared.devices["mac"]?.activities.first?.hasUnreadQuestion, false)
    XCTAssertEqual(cleared.devices["mac"]?.unreadThreadCount, 1)
  }

  func testQuestionDetectionIgnoresQuotedCodeAndAnsweredQuestions() {
    XCTAssertTrue(CodexQuestion.endsWithQuestion("Build passed. **Which target should I ship?**"))
    XCTAssertTrue(CodexQuestion.endsWithQuestion("Ready to release.\n\n- Should I deploy now?"))
    XCTAssertFalse(CodexQuestion.endsWithQuestion("Can we ship? Yes, the release is live."))
    XCTAssertFalse(CodexQuestion.endsWithQuestion("Build passed.\n> Which target should I ship?"))
    XCTAssertFalse(CodexQuestion.endsWithQuestion("Example:\n```\nCan I run this?\n```"))
    XCTAssertFalse(CodexQuestion.endsWithQuestion("The endpoint is /search?"))
  }
}
