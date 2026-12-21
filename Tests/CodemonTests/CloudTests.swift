import XCTest

@testable import Codemon

final class CloudTests: XCTestCase {
  private func blob(_ field: UInt8, _ bytes: Data) -> Data {
    precondition(bytes.count < 128)
    return Data([field << 3 | 2, UInt8(bytes.count)]) + bytes
  }

  private func row(_ id: String, active: Bool) -> Data {
    var bytes = Wire.text(14, id) + Wire.text(17, "Release")
    bytes += Wire.text(18, "codex_cloud")
    bytes += Data([234, 1, 2, active ? 34 : 18, 0])
    return blob(1, bytes)
  }

  func testCloudStatusAndNativeReceipts() async throws {
    let list = blob(1, row("first", active: true) + row("second", active: false))
    let position = blob(2, Wire.text(1, "start"))
    let entry = Wire.text(1, "second") + blob(2, blob(1, position))
    let page = list + blob(4, blob(1, entry))
    let rows = try await Cloud.collect { method, _ in
      if method == .threads { return try Wire(page) }
      var turns = Data()
      for (key, state) in [("last", 1), ("failed", 3), ("start", 1), ("older", 1)] {
        turns += self.blob(1, Wire.text(4, key) + Data([64, UInt8(state)]))
      }
      return try Wire(self.blob(1, turns))
    }
    XCTAssertEqual(rows.filter(\.running).map(\.key), ["first"])
    XCTAssertEqual(rows.flatMap(\.markers), ["start", "last"])
    var ledger = Ledger()
    let now = Date()
    _ = ledger.update(Snapshot(), at: now)
    let alerts = ledger.update(Snapshot(sessions: rows), at: now)
    XCTAssertEqual(alerts.count, 2)
    let session = try XCTUnwrap(rows.first { $0.key == "second" })
    XCTAssertEqual(session.notification(reminder: false).title, "Codex · Cloud · New reply")
    XCTAssertEqual(session.notification(reminder: false).body, "Release")
    XCTAssertEqual(
      ledger.update(Snapshot(sessions: rows), at: now.addingTimeInterval(300)).count, 2)
    _ = ledger.update(Snapshot(), at: now.addingTimeInterval(302))
    XCTAssertTrue(ledger.unread.isEmpty)
  }

  func testPagesAndDuplicates() async throws {
    let cursor = String(repeating: "x", count: 170)
    let rows = try await Cloud.collect { _, body in
      let query = try Wire(body)
      XCTAssertEqual(try query.child(6).string(1), "codex_cloud")
      if query.string(1) == cursor {
        return try Wire(self.blob(1, self.row("a", active: true) + self.row("b", active: false)))
      }
      return try Wire(self.blob(1, self.row("a", active: true)) + Wire.text(2, cursor))
    }
    XCTAssertEqual(rows.count, 2)
    XCTAssertTrue(rows.allSatisfy(\.receiptsUnavailable))
    XCTAssertEqual(rows.filter(\.running).count, 1)
  }

  func testMalformedFrames() throws {
    XCTAssertThrowsError(try Wire.response(Data([0, 0, 0, 0, 2, 1])))
    XCTAssertThrowsError(try Wire(Data([10, 127, 0])))
    XCTAssertThrowsError(try Wire(Data(repeating: 255, count: 12)))
    let bytes = Wire.text(1, "hello")
    XCTAssertEqual(try Wire.response(Wire.frame(bytes)).string(1), "hello")
  }

  func testAlwaysVisiblePressure() {
    let parts = MemoryBreakdown(app: 40, wired: 20, compressed: 8, total: 100)
    var memory = UsageReading("RAM", fraction: 0.68)
    memory.breakdown = parts
    let usage = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.5), memory: memory,
      disk: UsageReading("SSD", fraction: 0.89))
    XCTAssertEqual(usage.menuSuffix, "  Pressure 28%  SSD 89%")
  }
}
