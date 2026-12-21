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
}
struct MacReport: Codable, Equatable, Identifiable {
  let id: String
  let name: String
  let updated: Date
  let metrics: [Metric]
  var agents: [AgentCount]
  var activities: [Activity]
  var running: Int { agents.reduce(0) { $0 + $1.running } }
  var unread: Int { activities.reduce(0) { $0 + $1.replies.count } }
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
