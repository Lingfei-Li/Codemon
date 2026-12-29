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
  static let recap = "codemon.recap"
  static let bannerIdentifier = "codemon.unread"
  static let contextIdentifier = "codemon.context"
  static let quickReplyIdentifier = "codemon.quickReply"
}

private extension PhoneNotificationPlanner {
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

  static func contextRequest(for warning: PhoneContextWarning) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.title = "Codex · Context window nearly full"
    content.subtitle = warning.deviceName
    content.body = "\(warning.title) · \(warning.percent)% used"
    content.sound = .default
    content.userInfo = ["deviceID": warning.deviceID]
    return UNNotificationRequest(
      identifier: PhoneNotificationConstants.contextIdentifier, content: content, trigger: nil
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
}

@MainActor
final class PhoneNotificationManager {
  static let recapKey = "codemon.phone.recapAlerts"
  static let contextAlertsKey = "codemon.phone.contextAlertsEnabled"
  private static let ledgerDefaultsKey = "codemon.phone.notificationLedger"

  private let defaults: UserDefaults
  private var ledger: PhoneNotificationLedger
  private var previousTask: Task<Void, Never>?
  private var latestSyncID = UUID()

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
    if !PhoneLaunchMode.isFixture {
      // Tasks scheduled by an older build cannot re-check Mac activity when they fire.
      UNUserNotificationCenter.current().removePendingNotificationRequests(
        withIdentifiers: [PhoneNotificationConstants.bannerIdentifier])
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
    let syncID = UUID()
    latestSyncID = syncID
    let prior = previousTask
    previousTask = Task { @MainActor [weak self] in
      await prior?.value
      guard let self, latestSyncID == syncID else { return }
      await performSync(
        syncID: syncID,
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

  func notifyQuickReply(deviceID: String) async {
    guard !PhoneLaunchMode.isFixture else { return }
    let content = UNMutableNotificationContent()
    content.title = "Chat update"
    content.body = "Open Codemon to see the result."
    content.sound = .default
    content.userInfo = ["deviceID": deviceID]
    try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
      identifier: PhoneNotificationConstants.quickReplyIdentifier, content: content, trigger: nil))
  }

  func clearQuickReplyAlert() {
    guard !PhoneLaunchMode.isFixture else { return }
    let center = UNUserNotificationCenter.current()
    let ids = [PhoneNotificationConstants.quickReplyIdentifier]
    center.removePendingNotificationRequests(withIdentifiers: ids)
    center.removeDeliveredNotifications(withIdentifiers: ids)
  }

  func clearAll() {
    guard !PhoneLaunchMode.isFixture else { return }
    clearQuickReplyAlert()
    latestSyncID = UUID()
    let prior = previousTask
    previousTask = Task { @MainActor [weak self] in
      await prior?.value
      guard let self else { return }
      defaults.removeObject(forKey: "recap.seen")
      ledger = PhoneNotificationLedger()
      defaults.removeObject(forKey: Self.ledgerDefaultsKey)
      let center = UNUserNotificationCenter.current()
      let ids = [PhoneNotificationConstants.recap, PhoneNotificationConstants.bannerIdentifier, PhoneNotificationConstants.contextIdentifier]
      center.removePendingNotificationRequests(withIdentifiers: ids)
      center.removeDeliveredNotifications(withIdentifiers: ids)
    }
  }

  private func performSync(
    syncID: UUID,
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
    guard latestSyncID == syncID else { return }
    let legacyIDs = delivered.map(\.request.identifier).filter {
      $0 != PhoneNotificationConstants.recap && $0 != id && $0 != PhoneNotificationConstants.contextIdentifier &&
        $0 != PhoneNotificationConstants.quickReplyIdentifier
    }
    if !legacyIDs.isEmpty {
      center.removeDeliveredNotifications(withIdentifiers: legacyIDs)
    }
    if authorized && defaults.bool(forKey: Self.recapKey) {
      var seen = defaults.dictionary(forKey: "recap.seen") as? [String: String] ?? [:]
      for report in state.devices.values {
        guard let ready = report.recap,
          ready.shouldNotify(lastID: seen[report.id], now: Date()) else { continue }
        let content = UNMutableNotificationContent()
        content.title = "Your Codemon recap is ready"
        content.body = ready.latestFile == nil
          ? "Open the \(ready.month) recap in the menu bar on \(report.name)."
          : "Tap to view your \(ready.cardTitle)."
        content.sound = .default
        content.userInfo = ["deviceID": report.id]
        if let file = ready.latestFile { content.userInfo["recapID"] = file.id.uuidString }
        do {
          try await center.add(UNNotificationRequest(identifier: PhoneNotificationConstants.recap,
            content: content, trigger: nil))
          seen[report.id] = ready.id.uuidString
          defaults.set(seen, forKey: "recap.seen")
        } catch { continue }
        guard latestSyncID == syncID else { return }
      }
    }
    let hasExistingBanner = delivered.contains { $0.request.identifier == id }

    let plan = PhoneNotificationPlanner.plan(
      state: state,
      ledger: &ledger,
      now: Date(),
      newAlertsEnabled: authorized && newAlertsEnabled,
      remindersEnabled: authorized && remindersEnabled,
      contextAlertsEnabled: authorized && defaults.bool(forKey: Self.contextAlertsKey),
      hasExistingBanner: authorized && hasExistingBanner
    )
    persistLedger()

    if plan.clearContextBanner {
      center.removeDeliveredNotifications(
        withIdentifiers: [PhoneNotificationConstants.contextIdentifier])
    } else if let warning = plan.contextWarning {
      try? await center.add(PhoneNotificationPlanner.contextRequest(for: warning))
    }

    if plan.totalUnread == 0 {
      center.removeDeliveredNotifications(withIdentifiers: [id])
    } else if let immediate = plan.immediate {
      let request = PhoneNotificationPlanner.request(
        for: immediate,
        totalUnread: plan.totalUnread,
        multiDevice: plan.multiDevice
      )
      try? await center.add(request)
    }
  }

  private func persistLedger() {
    guard !PhoneLaunchMode.isFixture else { return }
    if let data = try? JSONEncoder().encode(ledger) {
      defaults.set(data, forKey: Self.ledgerDefaultsKey)
    }
  }
}
