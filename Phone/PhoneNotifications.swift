import Foundation
import UserNotifications

enum PhoneLaunchMode {
  static var isFixture: Bool {
    #if targetEnvironment(simulator)
      return ProcessInfo.processInfo.arguments.contains("-CodemonFixture")
    #else
      return false
    #endif
  }
}

enum PhoneNotificationConstants {
  static let bannerIdentifier = "codemon.unread"
  static let contextIdentifier = "codemon.context"
  static let reminderDelay: TimeInterval = 300
}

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

struct PhoneNotificationLedger: Codable, Equatable {
  var initialized = false
  var seen: Set<String> = []
  var reminded: Set<String> = []
  var scheduledKey: String?
  var scheduledFireDate: Date?
  var contextWarningKeys: Set<String>?
}

struct PhoneNotificationPlan {
  enum ImmediateKind {
    case newReply(PhoneUnreadItem)
    case reminder(PhoneUnreadItem)
    case quietUpdate(PhoneUnreadItem)
  }

  struct ScheduledReminder {
    let item: PhoneUnreadItem
    let fireDate: Date
    let delay: TimeInterval
  }

  let clearAll: Bool
  let totalUnread: Int
  let multiDevice: Bool
  let immediate: ImmediateKind?
  let scheduled: ScheduledReminder?
}

enum PhoneNotificationPlanner {
  static func plan(
    state: SyncState,
    ledger: inout PhoneNotificationLedger,
    now: Date,
    newAlertsEnabled: Bool,
    remindersEnabled: Bool,
    hasExistingBanner: Bool
  ) -> PhoneNotificationPlan {
    let items = collectUnreadItems(from: state)
    let activeKeys = Set(items.map(\.key))
    let multiDevice = state.devices.count > 1

    if let scheduledKey = ledger.scheduledKey,
      let fireDate = ledger.scheduledFireDate,
      fireDate <= now
    {
      if activeKeys.contains(scheduledKey) {
        ledger.reminded.insert(scheduledKey)
      }
      ledger.scheduledKey = nil
      ledger.scheduledFireDate = nil
    }

    ledger.reminded.formIntersection(activeKeys)

    guard !items.isEmpty else {
      ledger.initialized = true
      ledger.seen = []
      ledger.reminded = []
      ledger.scheduledKey = nil
      ledger.scheduledFireDate = nil
      return PhoneNotificationPlan(
        clearAll: true,
        totalUnread: 0,
        multiDevice: multiDevice,
        immediate: nil,
        scheduled: nil
      )
    }

    let previousSeen = ledger.seen
    let wasInitialized = ledger.initialized
    let newItems: [PhoneUnreadItem]

    if !wasInitialized {
      // Initial baseline: import existing unread items quietly without blasting alerts.
      ledger.initialized = true
      ledger.seen = activeKeys
      for item in items where now.timeIntervalSince(item.since) >= PhoneNotificationConstants.reminderDelay {
        ledger.reminded.insert(item.key)
      }
      newItems = []
    } else {
      newItems = items.filter { !previousSeen.contains($0.key) }
      ledger.seen = activeKeys
    }

    let unreadChanged = wasInitialized && previousSeen != activeKeys

    var overdueReminders: [PhoneUnreadItem] = []
    if remindersEnabled {
      for item in items
      where !ledger.reminded.contains(item.key)
        && now.timeIntervalSince(item.since) >= PhoneNotificationConstants.reminderDelay
      {
        ledger.reminded.insert(item.key)
        overdueReminders.append(item)
      }
    }

    let immediate: PhoneNotificationPlan.ImmediateKind?
    if newAlertsEnabled, let newest = newItems.last {
      immediate = .newReply(newest)
    } else if remindersEnabled, let overdue = overdueReminders.last {
      immediate = .reminder(overdue)
    } else if hasExistingBanner, unreadChanged, let latest = items.last {
      immediate = .quietUpdate(latest)
    } else {
      immediate = nil
    }

    var scheduled: PhoneNotificationPlan.ScheduledReminder?
    if remindersEnabled {
      if let next = items.first(where: { !ledger.reminded.contains($0.key) }) {
        let fireDate = next.since.addingTimeInterval(PhoneNotificationConstants.reminderDelay)
        let delay = max(1, fireDate.timeIntervalSince(now))
        scheduled = PhoneNotificationPlan.ScheduledReminder(
          item: next,
          fireDate: now.addingTimeInterval(delay),
          delay: delay
        )
        ledger.scheduledKey = next.key
        ledger.scheduledFireDate = now.addingTimeInterval(delay)
      } else {
        ledger.scheduledKey = nil
        ledger.scheduledFireDate = nil
      }
    } else {
      ledger.scheduledKey = nil
      ledger.scheduledFireDate = nil
    }

    return PhoneNotificationPlan(
      clearAll: false,
      totalUnread: items.count,
      multiDevice: multiDevice,
      immediate: immediate,
      scheduled: scheduled
    )
  }

  static func request(
    for kind: PhoneNotificationPlan.ImmediateKind,
    totalUnread: Int,
    multiDevice: Bool
  ) -> UNNotificationRequest {
    let content: UNMutableNotificationContent
    switch kind {
    case .newReply(let item):
      content = makeContent(
        item: item,
        suffix: "New reply",
        totalUnread: totalUnread,
        multiDevice: multiDevice,
        passive: false
      )
    case .reminder(let item):
      content = makeContent(
        item: item,
        suffix: "Unread for 5 min",
        totalUnread: totalUnread,
        multiDevice: multiDevice,
        passive: false
      )
    case .quietUpdate(let item):
      content = makeContent(
        item: item,
        suffix: nil,
        totalUnread: totalUnread,
        multiDevice: multiDevice,
        passive: true
      )
    }
    return UNNotificationRequest(
      identifier: PhoneNotificationConstants.bannerIdentifier,
      content: content,
      trigger: nil
    )
  }

  static func scheduledRequest(
    for reminder: PhoneNotificationPlan.ScheduledReminder,
    totalUnread: Int,
    multiDevice: Bool
  ) -> UNNotificationRequest {
    let content = makeContent(
      item: reminder.item,
      suffix: "Unread for 5 min",
      totalUnread: totalUnread,
      multiDevice: multiDevice,
      passive: false
    )
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: reminder.delay, repeats: false)
    return UNNotificationRequest(
      identifier: PhoneNotificationConstants.bannerIdentifier,
      content: content,
      trigger: trigger
    )
  }

  private static func makeContent(
    item: PhoneUnreadItem,
    suffix: String?,
    totalUnread: Int,
    multiDevice: Bool,
    passive: Bool
  ) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    let agentName = item.agent == "Claude" ? "Claude Code" : item.agent
    if let suffix {
      content.title = "\(agentName) · \(suffix)"
      if totalUnread > 1 {
        content.title += " · \(totalUnread) unread"
      }
    } else {
      content.title = "\(agentName) · \(totalUnread) unread"
    }

    if multiDevice {
      content.subtitle = item.deviceName
    }

    let cleanedTitle = item.title
      .split(whereSeparator: { $0.isWhitespace })
      .joined(separator: " ")
    content.body = cleanedTitle.isEmpty ? "Session \(item.activityID.prefix(8))" : cleanedTitle
    content.threadIdentifier = PhoneNotificationConstants.bannerIdentifier
    content.userInfo = [
      "deviceID": item.deviceID,
      "activityID": item.activityID,
    ]
    if passive {
      content.sound = nil
      content.interruptionLevel = .passive
    } else {
      content.sound = .default
      content.interruptionLevel = .active
    }
    return content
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

@MainActor
final class PhoneNotificationManager {
  static let contextAlertsKey = "codemon.phone.contextAlertsEnabled"
  private static let ledgerDefaultsKey = "codemon.phone.notificationLedger"

  private let defaults: UserDefaults
  private var ledger: PhoneNotificationLedger
  private var previousTask: Task<Void, Never>?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if !PhoneLaunchMode.isFixture,
      let data = defaults.data(forKey: Self.ledgerDefaultsKey),
      let decoded = try? JSONDecoder().decode(PhoneNotificationLedger.self, from: data)
    {
      self.ledger = decoded
    } else {
      self.ledger = PhoneNotificationLedger()
    }
  }

  func authorizationStatus() async -> UNAuthorizationStatus {
    guard !PhoneLaunchMode.isFixture else { return .notDetermined }
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    return settings.authorizationStatus
  }

  func requestAuthorization() async -> UNAuthorizationStatus {
    guard !PhoneLaunchMode.isFixture else { return .notDetermined }
    let center = UNUserNotificationCenter.current()
    _ = try? await center.requestAuthorization(options: [.alert, .sound])
    let settings = await center.notificationSettings()
    return settings.authorizationStatus
  }

  func sync(state: SyncState, newAlertsEnabled: Bool, remindersEnabled: Bool) {
    guard !PhoneLaunchMode.isFixture else { return }
    let prior = previousTask
    previousTask = Task { @MainActor [weak self] in
      await prior?.value
      guard let self else { return }
      await self.performSync(
        state: state,
        newAlertsEnabled: newAlertsEnabled,
        remindersEnabled: remindersEnabled
      )
    }
  }

  func syncAndWait(state: SyncState, newAlertsEnabled: Bool, remindersEnabled: Bool) async {
    guard !PhoneLaunchMode.isFixture else { return }
    sync(state: state, newAlertsEnabled: newAlertsEnabled, remindersEnabled: remindersEnabled)
    await previousTask?.value
  }

  func clearAll() {
    guard !PhoneLaunchMode.isFixture else { return }
    let prior = previousTask
    previousTask = Task { @MainActor [weak self] in
      await prior?.value
      guard let self else { return }
      ledger = PhoneNotificationLedger()
      defaults.removeObject(forKey: Self.ledgerDefaultsKey)
      let center = UNUserNotificationCenter.current()
      let ids = [PhoneNotificationConstants.bannerIdentifier, PhoneNotificationConstants.contextIdentifier]
      center.removePendingNotificationRequests(withIdentifiers: ids)
      center.removeDeliveredNotifications(withIdentifiers: ids)
    }
  }

  private func performSync(
    state: SyncState,
    newAlertsEnabled: Bool,
    remindersEnabled: Bool
  ) async {
    let center = UNUserNotificationCenter.current()
    let id = PhoneNotificationConstants.bannerIdentifier
    let settings = await center.notificationSettings()
    let authorized =
      settings.authorizationStatus == .authorized
      || settings.authorizationStatus == .provisional
      || settings.authorizationStatus == .ephemeral

    let delivered = await center.deliveredNotifications()
    let legacyIDs = delivered.map(\.request.identifier).filter {
      $0 != id && $0 != PhoneNotificationConstants.contextIdentifier
    }
    if !legacyIDs.isEmpty {
      center.removeDeliveredNotifications(withIdentifiers: legacyIDs)
    }
    let hasExistingBanner = delivered.contains { $0.request.identifier == id }

    let plan = PhoneNotificationPlanner.plan(
      state: state,
      ledger: &ledger,
      now: Date(),
      newAlertsEnabled: authorized && newAlertsEnabled,
      remindersEnabled: authorized && remindersEnabled,
      hasExistingBanner: hasExistingBanner
    )
    await syncContextWarnings(
      state: state,
      center: center,
      enabled: authorized && defaults.bool(forKey: Self.contextAlertsKey)
    )
    persistLedger()

    center.removePendingNotificationRequests(withIdentifiers: [id])

    if plan.clearAll {
      center.removeDeliveredNotifications(withIdentifiers: [id])
      return
    }

    guard authorized else { return }

    if let immediate = plan.immediate {
      let request = PhoneNotificationPlanner.request(
        for: immediate,
        totalUnread: plan.totalUnread,
        multiDevice: plan.multiDevice
      )
      do {
        try await center.add(request)
      } catch {
        // Delivery failure should not break sync state.
      }
      if plan.scheduled != nil {
        // Let the immediate delivery commit before scheduling a future replacement under the same ID.
        try? await Task.sleep(for: .milliseconds(250))
      }
    }

    if let scheduled = plan.scheduled {
      let request = PhoneNotificationPlanner.scheduledRequest(
        for: scheduled,
        totalUnread: plan.totalUnread,
        multiDevice: plan.multiDevice
      )
      do {
        try await center.add(request)
      } catch {
        // Scheduling failure will retry on the next refresh.
      }
    }
  }

  private func syncContextWarnings(
    state: SyncState,
    center: UNUserNotificationCenter,
    enabled: Bool
  ) async {
    let identifier = PhoneNotificationConstants.contextIdentifier
    let previousKeys = ledger.contextWarningKeys
    var currentKeys = Set<String>()
    var nextRequest: UNNotificationRequest?
    var hasFreshWarnings = false

    for report in state.devices.values.sorted(by: { $0.updated > $1.updated }) {
      for activity in report.contextWarnings {
        guard let percent = activity.contextWarningPercent else { continue }
        let key = report.id + "\u{1F}" + activity.id
        currentKeys.insert(key)
        guard !report.stale else { continue }
        hasFreshWarnings = true
        guard enabled, nextRequest == nil, previousKeys?.contains(key) == false else { continue }

        let content = UNMutableNotificationContent()
        content.title = "Codex · Context window nearly full"
        content.subtitle = report.name
        content.body = "\(activity.title) · \(percent)% used"
        content.sound = .default
        content.userInfo = ["deviceID": report.id]
        nextRequest = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
      }
    }
    ledger.contextWarningKeys = currentKeys
    if !enabled || !hasFreshWarnings {
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
    } else if let nextRequest {
      try? await center.add(nextRequest)
    }
  }

  private func persistLedger() {
    guard !PhoneLaunchMode.isFixture else { return }
    if let data = try? JSONEncoder().encode(ledger) {
      defaults.set(data, forKey: Self.ledgerDefaultsKey)
    }
  }
}
