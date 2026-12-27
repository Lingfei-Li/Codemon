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
  func testCodexLimitSnapshot() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent(".codex/sessions/2026/01/01")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let event = #"{"timestamp":"2026-01-01T12:00:00Z","payload":{"rate_limits":{"primary":{"used_percent":30,"window_minutes":300,"resets_at":1767276000},"secondary":{"used_percent":80,"window_minutes":10080}}}}"#
    try (event + "\n").write(to: folder.appendingPathComponent("rollout.jsonl"), atomically: true, encoding: .utf8)
    let limits = Scanner(home: home).codexLimits()
    XCTAssertEqual(limits.map(\.remaining), [70, 20])
    XCTAssertEqual(limits.map(\.window), ["5-hour", "Weekly"])
    XCTAssertNotNil(limits.first?.observed)
    XCTAssertNotNil(limits.first?.reset)
  }

  func testAntigravityQuotaReading() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent(".local/bin")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let executable = folder.appendingPathComponent("agy")
    let json = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.7,"reset_time":"2026-12-28T16:21:09Z"}]}]}}}"#
    try ("#!/bin/sh\nprintf '%s' '" + json + "'\n").write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    let limits = Scanner(home: home).gravityLimits()
    XCTAssertEqual(limits.first?.provider, "Antigravity · Gemini Models")
    XCTAssertEqual(limits.first?.remaining, 70)
    XCTAssertEqual(limits.first?.window, "5-hour")
    XCTAssertNotNil(limits.first?.reset)
  }

  func testProjectedLimitExhaustion() throws {
    var history = LimitHistory()
    func sample(_ seconds: Double, _ remaining: Int, reset: Double = 18000) -> AgentLimit {
      history.update([AgentLimit(id: "primary", provider: "Codex", window: "5-hour",
        remaining: remaining, reset: start.addingTimeInterval(reset),
        observed: start.addingTimeInterval(seconds), windowDuration: 18000)])[0]
    }

    XCTAssertNil(sample(0, 30).projectedExhaustion)
    XCTAssertNil(sample(60, 28).projectedExhaustion)
    let limit = sample(600, 20)
    let observed = start.addingTimeInterval(600)
    let exhaustion = try XCTUnwrap(limit.upcomingExhaustion(at: observed))
    XCTAssertEqual(exhaustion, start.addingTimeInterval(1800))
    XCTAssertEqual(AgentLimit.exhaustionDescription(exhaustion, now: observed), "Predicted exhaustion in 20m")
    XCTAssertNil(limit.upcomingExhaustion(at: observed.addingTimeInterval(901)))
    XCTAssertNil(limit.upcomingExhaustion(at: exhaustion))

    XCTAssertNil(sample(900, 50).projectedExhaustion) // Refill without a reset date change.
    XCTAssertNil(sample(1200, 45).projectedExhaustion)
    XCTAssertNotNil(sample(1500, 40).projectedExhaustion)
    XCTAssertNil(sample(1800, 20, reset: 19000).projectedExhaustion)
    XCTAssertNil(sample(6000, 10, reset: 19000).projectedExhaustion) // Idle gap.
    XCTAssertNotNil(sample(6600, 9, reset: 19000).projectedExhaustion) // Earlier usage still contributes.
    XCTAssertNil(sample(7200, 0, reset: 19000).projectedExhaustion)
    XCTAssertNil(sample(8000, 100).projectedExhaustion)
    XCTAssertNil(sample(8600, 98).projectedExhaustion) // Reset comes first.
  }

  func testMultiPeriodForecastDampensBurstsAndSurvivesRestart() throws {
    var history = LimitHistory()
    func sample(_ minute: Int, _ remaining: Int) -> Date? {
      history.update([AgentLimit(id: "primary", provider: "Codex", window: "5-hour",
        remaining: remaining, reset: start.addingTimeInterval(18000),
        observed: start.addingTimeInterval(Double(minute * 60)), windowDuration: 18000)])[0].projectedExhaustion
    }
    XCTAssertNil(sample(0, 60))
    XCTAssertNil(sample(60, 50))
    _ = sample(120, 40)
    _ = sample(150, 35)
    history = try JSONDecoder().decode(LimitHistory.self, from: JSONEncoder().encode(history))
    let predicted = try XCTUnwrap(sample(180, 15))
    // Overall 15 points/h, two-hour 17.5, half-hour 40 capped at 30.
    let seconds = predicted.timeIntervalSince(start.addingTimeInterval(10800))
    XCTAssertEqual(seconds, 15 * 3600 / 17.25, accuracy: 0.01)
    XCTAssertNil(sample(190, 90))
    XCTAssertNil(sample(210, 60)) // A single burst cannot establish a trend.
  }

  func testWeeklyForecastUsesDaysOfHistory() throws {
    var history = LimitHistory()
    func sample(_ hours: Double, _ remaining: Int) -> Date? {
      history.update([AgentLimit(id: "secondary", provider: "Codex", window: "Weekly",
        remaining: remaining, reset: start.addingTimeInterval(7 * 86400),
        observed: start.addingTimeInterval(hours * 3600), windowDuration: 7 * 86400)])[0].projectedExhaustion
    }
    XCTAssertNil(sample(0, 100))
    XCTAssertNil(sample(1, 95))
    XCTAssertNil(sample(2, 92))
    _ = sample(24, 80)
    _ = sample(72, 40)
    let predicted = try XCTUnwrap(sample(96, 10))
    // 22.5 points/day overall, 70/3 over three days, 30 over the last day.
    XCTAssertEqual(predicted.timeIntervalSince(start.addingTimeInterval(4 * 86400)),
      10 * 86400 / 23.5, accuracy: 0.01)
  }

  func testCodexLimitsUseNewestEventAndInvalidateCacheOnAccountChange() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent(".codex/sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let auth = home.appendingPathComponent(".codex/auth.json")
    func login(_ id: String, at time: Double) throws {
      try #"{"tokens":{"account_id":"\#(id)"}}"#.write(to: auth, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: auth.path)
    }
    func writeEvent(_ minute: String, used: Int, modified: Double) throws {
      let file = folder.appendingPathComponent(minute + ".jsonl")
      let event = #"{"timestamp":"1970-01-01T00:\#(minute):00Z","payload":{"rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":300,"resets_at":18000}}}}"#
      try event.write(to: file, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: file.path)
    }
    try login("first", at: 60)
    try writeEvent("10", used: 20, modified: 900)
    try writeEvent("12", used: 30, modified: 750)
    let scanner = Codemon.Scanner(home: home)
    XCTAssertEqual(scanner.codexLimits().first?.remaining, 70)
    try login("second", at: 960)
    XCTAssertTrue(scanner.codexLimits().isEmpty)
  }

  func testWeeklyForecastRecoversLogHistoryWithRoundingDrift() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent(".codex/sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let auth = home.appendingPathComponent(".codex/auth.json")
    try #"{"tokens":{"account_id":"current"}}"#.write(to: auth, atomically: true, encoding: .utf8)
    let log = folder.appendingPathComponent("rollout.jsonl")
    let events = [(0, 0, 604800), (4, 8, 604800), (8, 17, 604801), (10, 21, 604800)]
    let lines = events.map { hour, used, reset in
      let time = String(format: "%02d", hour)
      return #"{"timestamp":"1970-01-01T\#(time):00:00.000Z","payload":{"rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":10080,"resets_at":\#(reset)}}}}"#
    }
    try lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
    func read(loginHour: Int) throws -> AgentLimit {
      let login = Date(timeIntervalSince1970: Double(loginHour * 3600))
      try FileManager.default.setAttributes([.modificationDate: login], ofItemAtPath: auth.path)
      return try XCTUnwrap(Codemon.Scanner(home: home).codexLimits().first)
    }
    let limit = try read(loginHour: 0)
    let now = Date(timeIntervalSince1970: 36000)
    XCTAssertEqual(limit.remaining, 79)
    XCTAssertEqual(limit.forecastStatus(at: now), "Predicted exhaustion in 1d 13h")
    XCTAssertEqual(limit.forecastStatus(at: now.addingTimeInterval(901)), "Awaiting update")
    XCTAssertEqual(try read(loginHour: 7).forecastStatus(at: now), "Estimating pace…")
  }

  func testForecastExplainsWhenResetComesFirst() {
    var history = LimitHistory()
    func sample(_ minutes: Int, _ remaining: Int) -> String? {
      let now = start.addingTimeInterval(Double(minutes * 60))
      let limit = AgentLimit(id: "primary", provider: "Codex", window: "5-hour",
        remaining: remaining, reset: start.addingTimeInterval(18000), observed: now, windowDuration: 18000)
      return history.update([limit])[0].forecastStatus(at: now)
    }
    XCTAssertEqual(sample(0, 100), "No usage yet")
    XCTAssertEqual(sample(10, 99), "Estimating pace…")
    XCTAssertEqual(sample(20, 98), "Reset expected first")
    XCTAssertEqual(sample(30, 0), "Exhausted")
  }

  func testLimitResetCountdown() {
    let now = Date(timeIntervalSince1970: 0)
    XCTAssertEqual(AgentLimit.resetDescription(now.addingTimeInterval(3 * 86400 + 4 * 3600), now: now), "Resets in 3d 4h")
    XCTAssertEqual(AgentLimit.resetDescription(now.addingTimeInterval(90), now: now), "Resets in 2m")
    XCTAssertEqual(AgentLimit.resetDescription(now, now: now), "Reset time passed")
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

final class HomeLayoutTests: XCTestCase {
  func testOrderVisibilityHeightsAndReset() throws {
    let name = "HomeLayout.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var layout = HomeLayout.load(from: defaults)
    XCTAssertEqual(layout.visible, [.usage, .sessions, .context, .limits, .activity])
    layout.move(.usage, by: -1)
    layout.move(.activity, by: 1)
    XCTAssertEqual(layout.order, HomeSection.allCases)
    layout.move(.activity, by: -1)
    layout.hidden = [.context, .sessions]
    layout.heights[.activity] = 320
    layout.panelHeight = 800
    layout.save(to: defaults)
    let saved = HomeLayout.load(from: defaults)
    XCTAssertEqual(saved.visible, [.usage, .activity, .limits])
    XCTAssertEqual(saved, layout)
    layout.hidden = Set(HomeSection.allCases)
    XCTAssertTrue(layout.visible.isEmpty)
    HomeLayout().save(to: defaults)
    XCTAssertEqual(HomeLayout.load(from: defaults), HomeLayout())
  }

  func testAutoPanelHeightPersistsAndFitsTheScreen() throws {
    let name = "HomeLayout.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var layout = HomeLayout()
    XCTAssertEqual(layout.resolvedHeight(content: 300, screen: 900), 650)
    layout.panelHeight = nil
    layout.save(to: defaults)
    let auto = HomeLayout.load(from: defaults)
    XCTAssertNil(auto.panelHeight)
    XCTAssertEqual(auto.resolvedHeight(content: 325.5, screen: 900), 326)
    XCTAssertEqual(auto.resolvedHeight(content: 720, screen: 900), 720)
    XCTAssertEqual(auto.resolvedHeight(content: 1200, screen: 900), 860)
    XCTAssertEqual(auto.resolvedHeight(content: 0, screen: 900), 160)
    layout.panelHeight = 1000
    XCTAssertEqual(layout.resolvedHeight(content: 300, screen: 900), 860)
  }

  func testInvalidSizesAndDamagedLayoutUseDefaults() throws {
    let name = "HomeLayout.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var layout = HomeLayout()
    layout.panelHeight = -5
    layout.heights = [.usage: -50, .sessions: 100]
    layout.save(to: defaults)
    let saved = HomeLayout.load(from: defaults)
    XCTAssertEqual(saved.panelHeight, 650)
    XCTAssertEqual(saved.heights, [.sessions: 100])
    defaults.set(Data("broken".utf8), forKey: HomeLayout.key)
    XCTAssertEqual(HomeLayout.load(from: defaults), HomeLayout())
  }
}
