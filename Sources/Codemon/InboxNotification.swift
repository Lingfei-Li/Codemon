import Foundation
import UserNotifications

struct InboxNotification {
  static let identifier = "codemon.unread"
  static func legacyIdentifiers(_ delivered: [String]) -> [String] {
    delivered.filter { $0 != identifier && $0 != RecapController.notificationID }
  }
  static let providerKey = "codemon.provider"
  static let sessionKey = "codemon.sessionKey"
  let unread: [Reply]
  let sessions: [Session]
  let alerts: [Alert]

  // Prefer the newest reply over a simultaneous reminder. A read-only change
  // quietly refreshes an existing banner without reviving a dismissed one.
  func request(existing: Bool) -> UNNotificationRequest? {
    guard !unread.isEmpty else { return nil }
    let event = alerts.last(where: { !$0.reminder }) ?? alerts.last
    guard existing || event != nil else { return nil }
    let focus = event?.reply ?? unread.last!
    let content: UNMutableNotificationContent
    if let row = sessions.first(where: { $0.id == focus.session }) {
      content = row.notification(reminder: event?.reminder ?? false)
      content.userInfo = [Self.providerKey: row.provider.rawValue, Self.sessionKey: row.navigationKey ?? row.key]
      if event == nil {
        content.title = row.provider == .claude ? "Claude Code" : row.provider.rawValue
      }
    } else {
      content = UNMutableNotificationContent()
      content.title = "Codemon"
      content.body = "Open Codemon to review unread replies."
    }
    let unreadThreadCount = Set(unread.map(\.session)).count
    if unreadThreadCount > 1 || event == nil {
      content.title += " · \(unreadThreadCount) unread"
    }
    if event == nil {
      content.sound = nil
      content.interruptionLevel = .passive
    }
    content.threadIdentifier = Self.identifier
    return UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil)
  }
}

final class InboxDelivery {
  private let center = UNUserNotificationCenter.current()
  private var previous: Task<Void, Never>?
  private var first = true
  private var missingTitle = false

  // Called on the main queue. Finish earlier writes before clearing or replacing
  // them, including when the local and remote scans finish together.
  func update(_ inbox: InboxNotification, unreadChanged: Bool) {
    let focus = inbox.unread.last?.session
    let waiting = focus != nil && !inbox.sessions.contains { $0.id == focus }
    let titleArrived = missingTitle && !waiting
    missingTitle = waiting
    guard first || unreadChanged || titleArrived || !inbox.alerts.isEmpty else { return }
    let migrate = first
    first = false
    let prior = previous
    previous = Task { @MainActor [center] in
      await prior?.value
      let id = InboxNotification.identifier
      let delivered = await center.deliveredNotifications().map { $0.request.identifier }
      let legacy = InboxNotification.legacyIdentifiers(delivered)
      if migrate && !legacy.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: legacy)
      }
      if inbox.unread.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        return
      }
      if migrate && legacy.isEmpty && !delivered.contains(id) && !unreadChanged && inbox.alerts.isEmpty { return }
      guard
        let request = inbox.request(
          existing: delivered.contains(id) || (migrate && !legacy.isEmpty))
      else { return }
      do { try await center.add(request) } catch {
        NSLog("Notification failed: %@", error.localizedDescription)
      }
    }
  }
}

#if os(macOS)
enum NotificationIconDiagnostic {
  static let testMarkerKey = "codemon.iconTestToken"
  static let cleanupDelayNanoseconds: UInt64 = 12_000_000_000

  private final class BannerPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
      _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
      withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
      completionHandler([.banner, .list])
    }
  }

  static func makeRequest(
    existingContent: UNNotificationContent?, testToken: String = UUID().uuidString
  ) -> (request: UNNotificationRequest, testToken: String?) {
    let content = UNMutableNotificationContent()
    content.sound = nil
    content.interruptionLevel = .active
    content.threadIdentifier = InboxNotification.identifier

    if let existingContent {
      content.title = existingContent.title
      content.subtitle = existingContent.subtitle
      content.body = existingContent.body
      content.userInfo = existingContent.userInfo
      content.categoryIdentifier = existingContent.categoryIdentifier
      return (
        UNNotificationRequest(
          identifier: InboxNotification.identifier, content: content, trigger: nil),
        nil
      )
    }

    content.title = "Codemon"
    content.body = "Notification icon diagnostic test"
    content.userInfo = [testMarkerKey: testToken]
    return (
      UNNotificationRequest(
        identifier: InboxNotification.identifier, content: content, trigger: nil),
      testToken
    )
  }

  static func matchesTestToken(_ content: UNNotificationContent?, token: String) -> Bool {
    (content?.userInfo[testMarkerKey] as? String) == token
  }

  static func run() async -> Int32 {
    let center = UNUserNotificationCenter.current()
    let presenter = BannerPresenter()
    center.delegate = presenter
    let id = InboxNotification.identifier

    let delivered = await center.deliveredNotifications()
    let existing = delivered.first(where: { $0.request.identifier == id })
    let (request, testToken) = makeRequest(existingContent: existing?.request.content)

    // Remove the old delivered shared notification only immediately before reissuing
    // so macOS presents a fresh banner under the same identifier.
    center.removeDeliveredNotifications(withIdentifiers: [id])
    do {
      try await center.add(request)
    } catch {
      fputs("Notification icon diagnostic failed: \(error.localizedDescription)\n", stderr)
      return 1
    }

    if let testToken {
      print("Presented temporary Codemon icon test banner; cleaning up in 12s if unchanged.")
      try? await Task.sleep(nanoseconds: cleanupDelayNanoseconds)
      let current = await center.deliveredNotifications()
      if matchesTestToken(
        current.first(where: { $0.request.identifier == id })?.request.content, token: testToken)
      {
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.removePendingNotificationRequests(withIdentifiers: [id])
        print("Cleaned up temporary Codemon icon test banner.")
      } else {
        print("Skipped cleanup because delivered notification changed.")
      }
    } else {
      print("Re-presented existing Codemon inbox banner silently.")
    }

    withExtendedLifetime(presenter) {}
    return 0
  }
}
#endif
