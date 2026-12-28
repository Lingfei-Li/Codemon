import XCTest
@testable import Codemon

final class QuickReplyIntegrationTests: XCTestCase {
  private let directory = "/test/selected-project"

  private func row(_ provider: Provider = .codex, key: String = "one", busy: Bool = false) -> Session {
    Session(provider: provider, key: key, title: "Local", running: busy, markers: ["a", "b"],
      preview: "private text", quickReplyDirectory: directory, quickReplyMarker: "b")
  }

  private func inbox(_ sessions: [Session]) -> Ledger {
    var ledger = Ledger()
    ledger.unread = sessions.map { Reply(session: $0.id, marker: "b", since: Date()) }
    return ledger
  }

  func testAdvertiseIdleUnreadAcrossAllLocalProjects() throws {
    var other = row(key: "other")
    other.quickReplyDirectory = directory + "/subfolder"
    var stale = row(key: "stale")
    stale.quickReplyMarker = "a"
    let sessions = [row(), row(.cloud), row(.mini), row(key: "busy", busy: true), other, stale]
    var snapshot = Snapshot(sessions: sessions)
    let ledger = inbox(sessions)
    let candidates = ReplyCandidates(snapshot: snapshot, ledger: ledger)
    XCTAssertEqual(Set(candidates.offers.map(\.sessionID)), [row().id, other.id])
    XCTAssertTrue(ReplyCandidates(snapshot: snapshot, ledger: Ledger()).offers.isEmpty)
    snapshot.errors[.codex] = "offline"
    XCTAssertTrue(ReplyCandidates(snapshot: snapshot, ledger: ledger).offers.isEmpty)
    let request = QuickReplyRequest(id: "request", sessionID: row().id, marker: "b", prompt: "explain",
      created: Date(), status: .running)
    XCTAssertEqual(candidates.session(for: request)?.key, row().key)
    let changed = QuickReplyRequest(id: "request", sessionID: row().id, marker: "new", prompt: "explain",
      created: Date(), status: .running)
    XCTAssertNil(candidates.session(for: changed))
  }

  func testDashboardCarriesOnlyMetadataAndClearsCapabilityOnRead() throws {
    let snapshot = Snapshot(sessions: [row()])
    var ledger = inbox(snapshot.sessions)
    ledger.unread.append(Reply(session: row().id, marker: "a", since: Date()))
    let candidates = ReplyCandidates(snapshot: snapshot, ledger: ledger)
    var report = ReportMapper.makeReport(deviceID: "mac", deviceName: "Mac",
      snapshot: snapshot, ledger: ledger, usage: nil)
    let initial = PublishDigest(report: report)
    XCTAssertNil(report.quickReplyEnabled)
    report.applyQuickReplyOffers(candidates.offers)
    XCTAssertEqual(report.activities.first?.quickReplyMarker, "b")
    XCTAssertNotEqual(initial, PublishDigest(report: report))
    let ready = PublishDigest(report: report)
    report.quickReplyFinishedIDs = ["request"]
    XCTAssertNotEqual(ready, PublishDigest(report: report))
    let encoded = try SyncCoding.encode(report)
    XCTAssertNil(encoded.range(of: Data("private text".utf8)))
    XCTAssertNil(encoded.range(of: Data("selected-project".utf8)))
    let updated = SyncState(devices: ["mac": report]).applyingReads(deviceID: "mac", ids: [row().id + "/b"])
    let remaining = try XCTUnwrap(updated.devices["mac"]?.activities.first)
    XCTAssertNil(remaining.quickReplyMarker)
    XCTAssertEqual(remaining.replies.count, 1)
  }
}
