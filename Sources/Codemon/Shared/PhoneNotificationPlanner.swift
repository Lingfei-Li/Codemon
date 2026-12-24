import Foundation

struct PhoneUnreadItem: Equatable {
  let deviceID: String
  let deviceName: String
  let activityID: String
  let agent: String
  let title: String
  let replyID: String
  let since: Date

  var key: String {
    deviceID + "\u{1F}" + replyID
  }
}

struct PhoneContextWarning: Equatable {
  let deviceID: String
  let deviceName: String
  let activityID: String
  let title: String
  let percent: Int

  var key: String { deviceID + "\u{1F}" + activityID }
}

struct PhoneNotificationLedger: Codable, Equatable {
  var initialized = false
  var seen: Set<String> = []
  var reminded: Set<String> = []
  var deferredReplies: Set<String>?
  var contextWarningKeys: Set<String>?
}

struct PhoneNotificationPlan {
  enum ImmediateKind: Equatable {
    case newReply(PhoneUnreadItem)
    case reminder(PhoneUnreadItem)
    case quietUpdate(PhoneUnreadItem)
  }

  let totalUnread: Int
  let multiDevice: Bool
  let immediate: ImmediateKind?
  let contextWarning: PhoneContextWarning?
  let clearContextBanner: Bool
}

enum PhoneNotificationPlanner {
  private static let reminderDelay: TimeInterval = 300

  static func plan(
    state: SyncState,
    ledger: inout PhoneNotificationLedger,
    now: Date,
    newAlertsEnabled: Bool,
    remindersEnabled: Bool,
    contextAlertsEnabled: Bool,
    hasExistingBanner: Bool
  ) -> PhoneNotificationPlan {
    let eligibleMacs = Set(state.devices.values.filter {
      $0.allowsPhoneNotifications(at: now)
    }.map(\.id))
    let items = collectUnreadItems(from: state)
    let warnings = collectContextWarnings(from: state)
    let immediate = planUnread(
      items: items,
      eligibleMacs: eligibleMacs,
      ledger: &ledger,
      now: now,
      newAlertsEnabled: newAlertsEnabled,
      remindersEnabled: remindersEnabled,
      hasExistingBanner: hasExistingBanner
    )
    let contextWarning = planContext(
      warnings: warnings,
      eligibleMacs: eligibleMacs,
      ledger: &ledger,
      enabled: contextAlertsEnabled
    )

    return PhoneNotificationPlan(
      totalUnread: state.devices.values.reduce(0) { $0 + $1.unreadThreadCount },
      multiDevice: state.devices.count > 1,
      immediate: immediate,
      contextWarning: contextWarning,
      clearContextBanner: !contextAlertsEnabled || warnings.isEmpty
    )
  }

  private static func planUnread(
    items: [PhoneUnreadItem],
    eligibleMacs: Set<String>,
    ledger: inout PhoneNotificationLedger,
    now: Date,
    newAlertsEnabled: Bool,
    remindersEnabled: Bool,
    hasExistingBanner: Bool
  ) -> PhoneNotificationPlan.ImmediateKind? {
    let activeKeys = Set(items.map(\.key))
    let eligibleItems = items.filter { eligibleMacs.contains($0.deviceID) }
    ledger.reminded.formIntersection(activeKeys)

    guard ledger.initialized else {
      // Import existing unread activity without replaying notifications.
      ledger.initialized = true
      ledger.seen = activeKeys
      ledger.reminded = Set(items.filter {
        now.timeIntervalSince($0.since) >= reminderDelay
      }.map(\.key))
      return nil
    }

    let unreadChanged = ledger.seen != activeKeys
    let previousDeferred = ledger.deferredReplies ?? []
    let awaitingAlert = newAlertsEnabled ? items.filter {
      !ledger.seen.contains($0.key) || previousDeferred.contains($0.key)
    } : []
    ledger.seen = activeKeys
    ledger.deferredReplies = Set(awaitingAlert.filter {
      !eligibleMacs.contains($0.deviceID)
    }.map(\.key))

    let overdue = remindersEnabled ? eligibleItems.filter {
      !ledger.reminded.contains($0.key) && now.timeIntervalSince($0.since) >= reminderDelay
    } : []
    ledger.reminded.formUnion(overdue.map(\.key))

    if let newest = awaitingAlert.last(where: { eligibleMacs.contains($0.deviceID) }) {
      return .newReply(newest)
    }
    if let latest = overdue.last {
      return .reminder(latest)
    }
    if hasExistingBanner, unreadChanged, let latest = eligibleItems.last {
      return .quietUpdate(latest)
    }
    return nil
  }

  private static func planContext(
    warnings: [PhoneContextWarning],
    eligibleMacs: Set<String>,
    ledger: inout PhoneNotificationLedger,
    enabled: Bool
  ) -> PhoneContextWarning? {
    let activeKeys = Set(warnings.map(\.key))
    guard enabled, let previous = ledger.contextWarningKeys else {
      ledger.contextWarningKeys = activeKeys
      return nil
    }

    let newWarnings = warnings.filter {
      eligibleMacs.contains($0.deviceID) && !previous.contains($0.key)
    }
    ledger.contextWarningKeys = previous.intersection(activeKeys).union(newWarnings.map(\.key))
    return newWarnings.first
  }

  private static func collectContextWarnings(from state: SyncState) -> [PhoneContextWarning] {
    state.devices.values.sorted { lhs, rhs in
      if lhs.updated != rhs.updated { return lhs.updated > rhs.updated }
      return lhs.id < rhs.id
    }.flatMap { report in
      report.contextWarnings.compactMap { activity in
        guard let percent = activity.contextWarningPercent else { return nil }
        return PhoneContextWarning(
          deviceID: report.id,
          deviceName: report.name,
          activityID: activity.id,
          title: activity.title,
          percent: percent
        )
      }
    }
  }

  private static func collectUnreadItems(from state: SyncState) -> [PhoneUnreadItem] {
    var result: [PhoneUnreadItem] = []
    for report in state.devices.values {
      for activity in report.activities {
        for (replyID, since) in activity.replies {
          result.append(
            PhoneUnreadItem(
              deviceID: report.id,
              deviceName: report.name,
              activityID: activity.id,
              agent: activity.agent,
              title: activity.title,
              replyID: replyID,
              since: since
            )
          )
        }
      }
    }
    result.sort { lhs, rhs in
      if lhs.since != rhs.since {
        return lhs.since < rhs.since
      }
      return lhs.key < rhs.key
    }
    return result
  }
}
