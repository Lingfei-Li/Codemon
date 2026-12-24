import XCTest

@testable import Codemon

final class PhoneNotificationTests: XCTestCase {
  private let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

  func testReplyWaitsForFreshIdleReportAndIsDeliveredOnce() {
    var ledger = PhoneNotificationLedger(initialized: true, contextWarningKeys: [])
    let reply = Activity(id: "Codex/one", agent: "Codex", title: "Build", running: true,
      replies: ["reply": now])

    for status in [nil, false] as [Bool?] {
      let unavailable = report(id: "mac", idle: status, activities: [reply])
      let plan = plan([unavailable], ledger: &ledger)
      XCTAssertNil(plan.immediate)
      XCTAssertEqual(plan.totalUnread, 1)
    }

    let stale = report(id: "mac", idle: true, age: 91, activities: [reply])
    XCTAssertNil(plan([stale], ledger: &ledger).immediate)

    let idle = report(id: "mac", idle: true, age: 90, activities: [reply])
    guard case .newReply(let item) = plan([idle], ledger: &ledger).immediate else {
      return XCTFail("Expected the deferred reply after the Mac reported idle")
    }
    XCTAssertEqual(item.replyID, "reply")
    XCTAssertNil(plan([idle], ledger: &ledger).immediate)
  }

  func testReminderWaitsForIdleAndDoesNotFireAfterReplyIsRead() {
    var ledger = PhoneNotificationLedger(initialized: true, seen: ["mac\u{1F}reply"])
    var activity = Activity(id: "Codex/one", agent: "Codex", title: "Build", running: true,
      replies: ["reply": now.addingTimeInterval(-301)])
    let active = report(id: "mac", idle: false, activities: [activity])
    XCTAssertNil(plan([active], ledger: &ledger, newAlerts: false).immediate)
    XCTAssertTrue(ledger.reminded.isEmpty)

    let idle = report(id: "mac", idle: true, activities: [activity])
    guard case .reminder(let item) = plan([idle], ledger: &ledger, newAlerts: false).immediate else {
      return XCTFail("Expected the overdue reminder when the Mac went idle")
    }
    XCTAssertEqual(item.replyID, "reply")
    XCTAssertNil(plan([idle], ledger: &ledger, newAlerts: false).immediate)

    activity.replies = ["read-while-active": now.addingTimeInterval(-301)]
    XCTAssertNil(plan([report(id: "mac", idle: false, activities: [activity])],
      ledger: &ledger, newAlerts: false).immediate)
    activity.replies = [:]
    XCTAssertNil(plan([report(id: "mac", idle: true, activities: [activity])],
      ledger: &ledger, newAlerts: false).immediate)
  }

  func testContextAndPassiveUpdatesRespectEachReportingMac() {
    var ledger = PhoneNotificationLedger(initialized: true, contextWarningKeys: [])
    let warning = Activity(id: "Codex/one", agent: "Codex", title: "Build", running: true,
      replies: ["reply": now], contextWarningPercent: 85)
    let active = report(id: "active", idle: false, activities: [warning])

    let solo = plan([active], ledger: &ledger, newAlerts: false, existingBanner: true)
    XCTAssertNil(solo.immediate)
    XCTAssertNil(solo.contextWarning)

    let idle = report(id: "idle", idle: true, activities: [warning])
    let mixed = plan([active, idle], ledger: &ledger, newAlerts: false, existingBanner: true)
    XCTAssertEqual(mixed.contextWarning?.deviceID, "idle")
    guard case .quietUpdate(let item) = mixed.immediate else {
      return XCTFail("Expected a passive update from the idle Mac only")
    }
    XCTAssertEqual(item.deviceID, "idle")

    let newlyIdle = report(id: "active", idle: true, activities: [warning])
    XCTAssertEqual(plan([newlyIdle, idle], ledger: &ledger).contextWarning?.deviceID, "active")
    XCTAssertNil(plan([newlyIdle, idle], ledger: &ledger).contextWarning)
  }

  func testExistingUnreadAndContextWarningsAreImportedQuietly() {
    var ledger = PhoneNotificationLedger()
    let warning = Activity(id: "Codex/one", agent: "Codex", title: "Build", running: true,
      replies: ["reply": now.addingTimeInterval(-600)], contextWarningPercent: 85)
    let idle = report(id: "mac", idle: true, activities: [warning])
    let first = plan([idle], ledger: &ledger)
    XCTAssertNil(first.immediate)
    XCTAssertNil(first.contextWarning)
    XCTAssertEqual(first.totalUnread, 1)
    XCTAssertNil(plan([idle], ledger: &ledger).immediate)
  }

  private func report(id: String, idle: Bool?, age: TimeInterval = 0, activities: [Activity])
    -> MacReport
  {
    MacReport(id: id, name: id, updated: now.addingTimeInterval(-age), metrics: [],
      agents: [], activities: activities, phoneAlertsAllowed: idle)
  }

  private func plan(
    _ reports: [MacReport], ledger: inout PhoneNotificationLedger,
    newAlerts: Bool = true, existingBanner: Bool = false
  ) -> PhoneNotificationPlan {
    PhoneNotificationPlanner.plan(
      state: SyncState(devices: Dictionary(uniqueKeysWithValues: reports.map { ($0.id, $0) })),
      ledger: &ledger,
      now: now,
      newAlertsEnabled: newAlerts,
      remindersEnabled: true,
      contextAlertsEnabled: true,
      hasExistingBanner: existingBanner
    )
  }
}
