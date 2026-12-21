import XCTest

@testable import Codemon

final class MiniTests: XCTestCase {
  func testRemoteStatusAndFallback() throws {
    let json = """
      [{"key":"a","title":"First","running":1,"first":null,"markers":[]},
       {"key":"b","title":"Second","running":0,"first":"turn","markers":[]},
       {"key":"c","title":"Third","running":1,"first":"x","markers":["x","y"]}]
      """
    let sessions = try Mini.parse(Data(json.utf8))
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
}
