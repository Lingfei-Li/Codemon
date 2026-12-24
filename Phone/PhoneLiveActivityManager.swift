import ActivityKit
import Foundation

@MainActor
final class PhoneLiveActivityManager {
  private var pending: Task<Void, Never>?

  func schedule(report: MacReport?, enabled: Bool) {
    let previous = pending
    pending = Task {
      await previous?.value
      await self.apply(report: report, enabled: enabled)
    }
  }

  private func apply(report: MacReport?, enabled: Bool) async {
    let activities = ActivityKit.Activity<CodemonActivityAttributes>.activities
    guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
      let report, report.running > 0 || report.unreadThreadCount > 0
    else {
      for activity in activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      return
    }

    let state = CodemonActivityAttributes.ContentState(
      deviceName: report.name, running: report.running, unread: report.unreadThreadCount,
      updated: report.updated
    )
    let content = ActivityContent(state: state, staleDate: report.updated.addingTimeInterval(180))
    if let activity = activities.first {
      await activity.update(content)
      for extra in activities.dropFirst() {
        await extra.end(nil, dismissalPolicy: .immediate)
      }
    } else {
      _ = try? ActivityKit.Activity<CodemonActivityAttributes>.request(attributes: CodemonActivityAttributes(), content: content)
    }
  }
}
