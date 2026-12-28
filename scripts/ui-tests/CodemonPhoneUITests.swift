import Foundation
import XCTest

final class CodemonPhoneUITests: XCTestCase {
  private let targetBundleID = "com.lingfei-li.Codemon.Phone"

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  private func launchFixtureApp() -> XCUIApplication {
    let app = XCUIApplication(bundleIdentifier: targetBundleID)
    app.terminate()
    app.launchArguments = ["-CodemonFixture"]
    app.launch()
    return app
  }

  private func saveScreenshot(named name: String, pathEnvKey: String) {
    let screenshot = XCUIScreen.main.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)

    if let rawPath = ProcessInfo.processInfo.environment[pathEnvKey], !rawPath.isEmpty {
      let url = URL(fileURLWithPath: rawPath)
      try? FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try? screenshot.pngRepresentation.write(to: url, options: .atomic)
    }
  }

  private func scrollToElement(
    _ element: XCUIElement,
    in scrollView: XCUIElement,
    maxSwipes: Int = 5
  ) -> Bool {
    if element.exists && element.isHittable {
      return true
    }
    for _ in 0..<maxSwipes {
      scrollView.swipeUp()
      if element.exists && element.isHittable {
        return true
      }
    }
    return element.exists
  }

  func testExportedFixtureRenders() throws {
    let env = ProcessInfo.processInfo.environment
    let expectedDevices = Int(env["CODEMON_EXPECTED_DEVICES"] ?? "") ?? 1
    let expectedRunning = Int(env["CODEMON_EXPECTED_RUNNING"] ?? "")
    let expectedUnread = Int(env["CODEMON_EXPECTED_UNREAD"] ?? "")

    let app = launchFixtureApp()

    let fixtureBanner = app.descendants(matching: .any)["phone.fixtureBanner"]
    XCTAssertTrue(
      fixtureBanner.waitForExistence(timeout: 10),
      "Expected Fixture Mode banner to appear in -CodemonFixture mode"
    )

    if expectedDevices == 0 {
      let emptyState = app.descendants(matching: .any)["phone.emptyState"]
      XCTAssertTrue(emptyState.waitForExistence(timeout: 5), "Expected empty state for 0 devices")
      return
    }

    let dashboard = app.descendants(matching: .any)["phoneDashboard"]
    XCTAssertTrue(dashboard.waitForExistence(timeout: 10), "Expected phoneDashboard to render")

    let runningCard = app.descendants(matching: .any)["dashboard.runningCard"]
    let unreadCard = app.descendants(matching: .any)["dashboard.unreadCard"]
    XCTAssertTrue(runningCard.waitForExistence(timeout: 5), "Expected running summary card")
    XCTAssertTrue(unreadCard.waitForExistence(timeout: 5), "Expected unread summary card")

    if let expectedRunning {
      XCTAssertTrue(
        runningCard.label.contains("Running, \(expectedRunning)"),
        "Expected running card label to contain 'Running, \(expectedRunning)', got '\(runningCard.label)'"
      )
    }
    if let expectedUnread {
      XCTAssertTrue(
        unreadCard.label.contains("Unread, \(expectedUnread)"),
        "Expected unread card label to contain 'Unread, \(expectedUnread)', got '\(unreadCard.label)'"
      )
    }

    let sessionsSection = app.descendants(matching: .any)["dashboard.sessionsSection"]
    let metricsSection = app.descendants(matching: .any)["dashboard.metricsSection"]
    let activitySection = app.descendants(matching: .any)["dashboard.activitySection"]
    XCTAssertTrue(sessionsSection.exists, "Expected Sessions section")
    XCTAssertTrue(metricsSection.exists, "Expected System metrics section")
    XCTAssertTrue(activitySection.exists, "Expected Activity section")
  }

  func testSyntheticFixtureDashboardAndMarkRead() throws {
    let app = launchFixtureApp()

    let fixtureBanner = app.descendants(matching: .any)["phone.fixtureBanner"]
    XCTAssertTrue(
      fixtureBanner.waitForExistence(timeout: 10),
      "Expected Fixture Mode banner in synthetic test"
    )

    let dashboard = app.descendants(matching: .any)["phoneDashboard"]
    XCTAssertTrue(dashboard.waitForExistence(timeout: 10), "Expected phoneDashboard to appear")

    let expectedSections = [
      "dashboard.metricsSection",
      "dashboard.sessionsSection",
      "dashboard.agentLimitsSection",
      "dashboard.contextWarningsSection",
      "dashboard.activitySection",
    ]
    let sections = dashboard.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier IN %@", expectedSections))
    XCTAssertEqual(sections.allElementsBoundByIndex.map(\.identifier), expectedSections)

    let runningCard = app.descendants(matching: .any)["dashboard.runningCard"]
    let unreadCard = app.descendants(matching: .any)["dashboard.unreadCard"]
    XCTAssertTrue(runningCard.waitForExistence(timeout: 5))
    XCTAssertTrue(unreadCard.waitForExistence(timeout: 5))

    XCTAssertTrue(
      runningCard.label.contains("Running, 2"),
      "Expected 'Running, 2', got '\(runningCard.label)'"
    )
    XCTAssertTrue(
      unreadCard.label.contains("Unread, 2"),
      "Expected two unread threads across three replies, got '\(unreadCard.label)'"
    )

    // Capture full dashboard before mark-read actions.
    sleep(1)
    saveScreenshot(named: "phone-dashboard", pathEnvKey: "CODEMON_SCREENSHOT_BEFORE")

    let scrollView = app.scrollViews["phone.dashboardScrollView"]

    // Step 1: Mark a single activity read (2 unread replies -> remaining 1).
    let firstMarkRead = app.buttons["dashboard.clearActivityButton.Codex/synth-1"]
    XCTAssertTrue(
      scrollToElement(firstMarkRead, in: scrollView),
      "Expected Mark Read button for Codex/synth-1"
    )
    firstMarkRead.tap()

    let afterSinglePredicate = NSPredicate(format: "label CONTAINS %@", "Unread, 1")
    expectation(for: afterSinglePredicate, evaluatedWith: unreadCard)
    waitForExpectations(timeout: 8)
    XCTAssertTrue(
      runningCard.label.contains("Running, 2"),
      "Expected running count to remain 2 after single mark-read, got '\(runningCard.label)'"
    )

    // Step 2: Mark all remaining replies read (1 -> 0).
    let clearAllButton = app.buttons["dashboard.clearAllButton"]
    if !clearAllButton.isHittable {
      scrollView.swipeDown()
    }
    XCTAssertTrue(
      clearAllButton.waitForExistence(timeout: 5),
      "Expected Mark All Read button while 1 unread remains"
    )
    clearAllButton.tap()

    let afterAllPredicate = NSPredicate(format: "label CONTAINS %@", "Unread, 0")
    expectation(for: afterAllPredicate, evaluatedWith: unreadCard)
    waitForExpectations(timeout: 8)

    XCTAssertFalse(
      clearAllButton.exists,
      "Expected Mark All Read button to disappear once unread reaches 0"
    )
    XCTAssertTrue(
      runningCard.label.contains("Running, 2"),
      "Expected running count to remain 2 after Mark All Read, got '\(runningCard.label)'"
    )

    // Scroll back to top so hero summary + device header are clearly visible in after screenshot.
    scrollView.swipeDown()
    scrollView.swipeDown()
    sleep(1)
    saveScreenshot(named: "phone-after", pathEnvKey: "CODEMON_SCREENSHOT_AFTER")
  }
}

extension CodemonPhoneUITests {
  func testSyntheticActivityShortcuts() {
    let app = launchFixtureApp()
    let scroll = app.scrollViews["phone.dashboardScrollView"]
    let row = app.buttons["dashboard.quickReply.Codex/synth-1"]
    for name in ["running", "unread"] {
      let card = app.descendants(matching: .any)["dashboard.\(name)Card"]
      XCTAssertTrue(card.waitForExistence(timeout: 10))
      if !card.isHittable { scroll.swipeDown() }
      if !card.isHittable { scroll.swipeUp(velocity: .slow) }
      card.tap()
      XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTAssertTrue(row.label.contains("Chat"))
      let status = app.descendants(matching: .any)["dashboard.statusOnly.Claude/synth-2"]
      XCTAssertTrue(status.label.contains("Status only"))
      XCTAssertFalse(app.buttons["dashboard.quickReply.Claude/synth-2"].exists)
      row.tap()
      let done = app.buttons["Done"]
      XCTAssertTrue(done.waitForExistence(timeout: 5))
      XCTAssertTrue(app.navigationBars["Refactor SQLite connection pool for async readers"].exists)
      done.tap()
      XCTAssertTrue(app.buttons["dashboard.clearActivityButton.Codex/synth-1"].waitForExistence(timeout: 4))
    }
  }
}
