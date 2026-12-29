import XCTest

@testable import Codemon

final class RecapTests: XCTestCase {
  private let zone = TimeZone(secondsFromGMT: 8 * 3600)!
  private func date(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value + "+08:00")!
  }

  func testLocalMonthEndAndCatchUp() {
    let before = date("2024-02-29T19:59:59")
    let due = before.addingTimeInterval(1)
    let wake = date("2024-03-01T08:00:00")
    XCTAssertNil(RecapPeriod.due(now: before, since: before, zone: zone))
    XCTAssertEqual(RecapPeriod.due(now: due, since: before, zone: zone)?.lastDay, 29)
    XCTAssertEqual(RecapPeriod.due(now: wake, since: before, zone: zone)?.key, "2024-02")
    XCTAssertNil(RecapPeriod.due(now: wake, since: due, zone: zone))
    XCTAssertEqual(
      RecapPeriod.due(
        now: date("2025-01-01T01:00:00"),
        since: date("2024-12-31T12:00:00"), zone: zone)?.key, "2024-12")
  }

  func testInputBoundsAndMirrors() throws {
    let now = date("2025-01-02T00:00:00")
    let p = RecapPeriod(month: now, now: now, zone: zone)
    let input = Recap.input(
      [
        .init(date: p.previous.addingTimeInterval(-1), source: .local),
        .init(date: p.previous, source: .gravity),
        .init(date: p.start, source: .local, id: "private-id", turn: "private-turn"),
        .init(date: p.start, source: .mini, id: "private-id"),
        .init(date: p.start, source: .cloud, turn: "private-turn"),
        .init(date: now.addingTimeInterval(-1), source: .cloud, turn: "other"),
        .init(date: now, source: .claude),
      ], period: p)
    XCTAssertEqual(input.days.count, 2)
    XCTAssertEqual(input.days.flatMap(\.events).map(\.m), [0, 1439])
    XCTAssertEqual(input.previous.flatMap(\.events).count, 1)
    XCTAssertFalse(
      String(decoding: try JSONEncoder().encode(input), as: UTF8.self).contains("private"))
    XCTAssertNil(Recap.file("../2025-01"))
  }

  func testRecapFilesSurviveCloudKitCodingAndRegeneration() throws {
    let old = RecapFile(id: UUID(), month: "2025-12")
    let jan = RecapFile(id: UUID(), month: "2026-01")
    let replacement = RecapFile(id: UUID(), month: old.month)
    let files = replacement.replacingMonth(in: [old, jan])
    XCTAssertEqual(files, [jan, replacement])
    let alert = RecapNotice(
      month: replacement.month, created: Date(), id: replacement.id, files: files)
    var mac = MacReport(
      id: "mac", name: "Mac", updated: Date(), metrics: [], agents: [], activities: [])
    mac.recap = alert
    let payload = SyncPayload().mergingReport(mac).payload
    let result = try SyncCoding.decode(SyncPayload.self, from: SyncCoding.encode(payload))
    XCTAssertEqual(result.devices["mac"]?.recap?.latestFile, replacement)
    XCTAssertEqual(result.devices["mac"]?.recap?.files, files)
  }

  func testOldRecapNoticesAndUnsafeFilenames() throws {
    let old = RecapNotice(month: "2025-12", created: Date(), id: UUID())
    let decoded = try JSONDecoder().decode(RecapNotice.self, from: JSONEncoder().encode(old))
    XCTAssertNil(decoded.latestFile)
    XCTAssertFalse(RecapFile(id: UUID(), month: "../2026-01").validMonth)
    XCTAssertFalse(RecapFile(id: UUID(), month: "2026-13").validMonth)
    XCTAssertEqual(RecapFile(id: UUID(), month: "2026-01").filename, "Codemon-2026-01.html")
  }

  func testCardShowsReportMonthEvenWhenGeneratedLater() {
    let notice = RecapNotice(month: "2024-12", created: date("2025-01-01T08:00:00"), id: UUID())
    XCTAssertEqual(notice.cardTitle, "December 2024 recap")
  }

  func testInboxMigrationPreservesRecap() {
    let delivered = [InboxNotification.identifier, RecapController.notificationID, "legacy-reply"]
    XCTAssertEqual(InboxNotification.legacyIdentifiers(delivered), ["legacy-reply"])
  }

  func testCompanionIgnoresRepeatedAndStaleAlerts() throws {
    let now = Date()
    let notice = RecapNotice(month: "2025-01", created: now, id: UUID())
    var report = MacReport(
      id: "mac", name: "Mac", updated: now, metrics: [], agents: [], activities: [])
    let initial = PublishDigest(report: report)
    report.recap = notice
    XCTAssertNotEqual(initial, PublishDigest(report: report))
    let received = try JSONDecoder().decode(MacReport.self, from: JSONEncoder().encode(report))
    let synced = try XCTUnwrap(received.recap)
    XCTAssertTrue(synced.shouldNotify(lastID: nil, now: now))
    XCTAssertFalse(synced.shouldNotify(lastID: notice.id.uuidString, now: now))
    XCTAssertFalse(synced.shouldNotify(lastID: nil, now: now.addingTimeInterval(7 * 86400)))
  }
}
