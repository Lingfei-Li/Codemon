import Foundation
import UserNotifications

struct InboxNotification {
  static let identifier = "codemon.unread"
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
      if event == nil {
        content.title = row.provider == .claude ? "Claude Code" : row.provider.rawValue
      }
    } else {
      content = UNMutableNotificationContent()
      content.title = "Codemon"
      content.body = "Open Codemon to review unread replies."
    }
    if unread.count > 1 || event == nil {
      content.title += " · \(unread.count) unread"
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
      let legacy = delivered.filter { $0 != id }
      if migrate && !legacy.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: legacy)
      }
      if inbox.unread.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        return
      }
      if migrate && legacy.isEmpty && !unreadChanged && inbox.alerts.isEmpty { return }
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
