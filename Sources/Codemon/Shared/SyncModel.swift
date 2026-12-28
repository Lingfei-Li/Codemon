import Foundation

struct Metric: Codable, Equatable, Identifiable {
  let label: String
  let fraction: Double?
  let detail: String
  var id: String { label }
}
struct AgentCount: Codable, Equatable, Identifiable {
  let name: String
  let running: Int
  let unread: Int?
  let issue: String?
  var id: String { name }
}
struct Activity: Codable, Equatable, Identifiable {
  let id: String
  let agent: String
  let title: String
  let running: Bool
  var replies: [String: Date]
  var contextWarningPercent: Int? = nil
  var questionReplyID: String? = nil
  var quickReplyMarker: String? = nil

  var hasUnreadQuestion: Bool {
    questionReplyID.map { replies[$0] != nil } ?? false
  }
}
struct AgentLimit: Codable, Equatable, Identifiable {
  let id: String
  let provider: String
  let window: String
  let remaining: Int
  let reset: Date?
  let observed: Date?
  var windowDuration: TimeInterval? = nil

  // Only the forecast is synced. Account identifiers and samples stay on the Mac.
  var projectedExhaustion: Date? = nil
  var resetsBeforeExhaustion: Bool? = nil

  func forecastStatus(at now: Date) -> String? {
    guard let reset, reset > now, let observed, windowDuration != nil else { return nil }
    if now.timeIntervalSince(observed) > 15 * 60 { return "Awaiting update" }
    if remaining == 0 { return "Exhausted" }
    if remaining == 100 { return "No usage yet" }
    if let exhaustion = upcomingExhaustion(at: now) {
      return Self.exhaustionDescription(exhaustion, now: now)
    }
    if projectedExhaustion != nil { return "Awaiting update" }
    return resetsBeforeExhaustion == true ? "Reset expected first" : "Estimating pace…"
  }

  func upcomingExhaustion(at now: Date) -> Date? {
    guard let projectedExhaustion, let observed, let reset,
      observed <= now, now.timeIntervalSince(observed) <= 15 * 60,
      now < projectedExhaustion, projectedExhaustion < reset else { return nil }
    return projectedExhaustion
  }

  static func observationDescription(_ observed: Date, now: Date = Date()) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .abbreviated
    return formatter.localizedString(for: observed, relativeTo: now)
  }

  static func exhaustionDescription(_ exhaustion: Date, now: Date = Date()) -> String {
    let seconds = exhaustion.timeIntervalSince(now)
    guard seconds > 0 else { return "Predicted exhaustion: now" }
    let minutes = Int(ceil(seconds / 60))
    let days = minutes / 1440
    let hours = (minutes % 1440) / 60
    if days > 0 { return "Predicted exhaustion in \(days)d \(hours)h" }
    if hours > 0 { return "Predicted exhaustion in \(hours)h \(minutes % 60)m" }
    return "Predicted exhaustion in \(minutes)m"
  }

  static func resetDescription(_ reset: Date, now: Date = Date()) -> String {
    let seconds = reset.timeIntervalSince(now)
    guard seconds > 0 else { return "Reset time passed" }
    let minutes = Int(ceil(seconds / 60))
    let days = minutes / 1440
    let hours = (minutes % 1440) / 60
    let remainingMinutes = minutes % 60
    if days > 0 { return "Resets in \(days)d \(hours)h" }
    if hours > 0 { return "Resets in \(hours)h \(remainingMinutes)m" }
    return "Resets in \(remainingMinutes)m"
  }
}

struct MacReport: Codable, Equatable, Identifiable {
  static let phoneNotificationIdleInterval: TimeInterval = 300
  // A normal report arrives at least once a minute while the monitor is online.
  static let phoneNotificationReportLifetime: TimeInterval = 90

  let id: String
  let name: String
  let updated: Date
  let metrics: [Metric]
  var agents: [AgentCount]
  var activities: [Activity]
  var agentLimits: [AgentLimit]? = nil
  var phoneAlertsAllowed: Bool? = nil
  var recap: RecapNotice? = nil
  var quickReplyEnabled: Bool? = nil
  var quickReplyOpenSessions: Bool? = nil
  var quickReplyFinishedIDs: [String]? = nil

  func allowsPhoneNotifications(at now: Date) -> Bool {
    phoneAlertsAllowed == true
      && abs(now.timeIntervalSince(updated)) <= Self.phoneNotificationReportLifetime
  }

  var contextWarnings: [Activity] {
    activities.filter { $0.running && $0.contextWarningPercent != nil }
  }
  var running: Int { agents.reduce(0) { $0 + $1.running } }
  var unread: Int { activities.reduce(0) { $0 + $1.replies.count } }
  var unreadThreadCount: Int { activities.lazy.filter { !$0.replies.isEmpty }.count }
  var stale: Bool { Date().timeIntervalSince(updated) > 180 }
}

struct SyncState: Codable, Equatable {
  var devices: [String: MacReport] = [:]

  init(devices: [String: MacReport] = [:]) {
    self.devices = devices
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    devices = try container.decodeIfPresent([String: MacReport].self, forKey: .devices) ?? [:]
  }

  struct ChatTarget {
    let deviceID: String
    let activity: Activity
  }

  // A remote monitor can also report a conversation owned by a synced Mac.
  // Resolve only exact, unambiguous thread IDs. Titles and Mac names can collide.
  func chatTargets(for report: MacReport) -> [String: ChatTarget] {
    var result: [String: ChatTarget] = [:]
    for row in report.activities {
      if row.id.hasPrefix("Codex/"), report.quickReplyEnabled == true {
        result[row.id] = ChatTarget(deviceID: report.id, activity: row)
      } else if row.id.hasPrefix("Codex · Mac mini/") {
        let key = String(row.id.dropFirst("Codex · Mac mini/".count))
        guard UUID(uuidString: key) != nil else { continue }
        let matches = devices.values.compactMap { device -> ChatTarget? in
          guard device.id != report.id, !device.stale, device.quickReplyEnabled == true,
            let local = device.activities.first(where: { $0.id == "Codex/" + key })
          else { return nil }
          return ChatTarget(deviceID: device.id, activity: local)
        }
        if matches.count == 1 { result[row.id] = matches[0] }
      }
    }
    return result
  }

  func applyingReads(deviceID: String, ids: Set<String>) -> SyncState {
    guard !ids.isEmpty, var report = devices[deviceID] else { return self }
    var removedByAgent = [String: Int]()
    var remaining = [Activity]()
    remaining.reserveCapacity(report.activities.count)
    for var activity in report.activities {
      let before = activity.replies.count
      for id in ids {
        activity.replies.removeValue(forKey: id)
      }
      if let marker = activity.quickReplyMarker, activity.replies["\(activity.id)/\(marker)"] == nil {
        activity.quickReplyMarker = nil
      }
      let removed = before - activity.replies.count
      if removed > 0 {
        removedByAgent[activity.agent, default: 0] += removed
      }
      if activity.running || !activity.replies.isEmpty {
        remaining.append(activity)
      }
    }
    report.activities = remaining
    if !removedByAgent.isEmpty {
      report.agents = report.agents.map { agent in
        guard let unread = agent.unread, let removed = removedByAgent[agent.name], removed > 0
        else { return agent }
        return AgentCount(
          name: agent.name,
          running: agent.running,
          unread: max(0, unread - removed),
          issue: agent.issue
        )
      }
    }
    var next = self
    next.devices[deviceID] = report
    return next
  }
}
