import UserNotifications
import XCTest

@testable import Codemon

final class InboxTests: XCTestCase {
  let local = Session(
    provider: .codex, key: "a", title: "Build app", running: false, markers: ["a"])
  let remote = Session(
    provider: .mini, key: "b", title: "Run tests", running: false, markers: ["b"])
  func reply(_ session: Session) -> Reply {
    Reply(session: session.id, marker: session.key, since: Date())
  }

  func testBatchAndReminderShareOneIdentifier() throws {
    let a = reply(local)
    let b = reply(remote)
    let batch = InboxNotification(
      unread: [a, b], sessions: [local, remote],
      alerts: [
        Alert(reply: a, reminder: false), Alert(reply: b, reminder: false),
        Alert(reply: a, reminder: true),
      ])
    let first = try XCTUnwrap(batch.request(existing: false))
    XCTAssertEqual(first.content.body, "Run tests")
    XCTAssertEqual(first.content.userInfo[InboxNotification.providerKey] as? String, Provider.mini.rawValue)
    XCTAssertEqual(first.content.userInfo[InboxNotification.sessionKey] as? String, remote.key)
    XCTAssertTrue(first.content.title.contains("Mac mini"))
    XCTAssertTrue(first.content.title.contains("2 unread"))
    let reminder = InboxNotification(
      unread: [a, b], sessions: [local, remote], alerts: [Alert(reply: a, reminder: true)])
    let next = try XCTUnwrap(reminder.request(existing: true))
    XCTAssertEqual(next.identifier, first.identifier)
    XCTAssertEqual(next.content.threadIdentifier, first.content.threadIdentifier)
    XCTAssertEqual(next.content.body, "Build app")
    XCTAssertEqual(next.content.userInfo[InboxNotification.providerKey] as? String, Provider.codex.rawValue)
    XCTAssertEqual(next.content.userInfo[InboxNotification.sessionKey] as? String, local.key)
    XCTAssertTrue(next.content.title.contains("5 min"))
  }

  func testPartialReadAndDismissal() throws {
    let inbox = InboxNotification(unread: [reply(local)], sessions: [local], alerts: [])
    let updated = try XCTUnwrap(inbox.request(existing: true))
    XCTAssertEqual(updated.content.title, "Codex · 1 unread")
    XCTAssertEqual(updated.content.body, "Build app")
    XCTAssertNil(updated.content.sound)
    XCTAssertEqual(updated.content.interruptionLevel, .passive)
    XCTAssertNil(inbox.request(existing: false))
    XCTAssertNil(InboxNotification(unread: [], sessions: [], alerts: []).request(existing: true))
  }
  func testNotificationAgentRouting() {
    for provider in [Provider.codex, .mini, .cloud] {
      XCTAssertEqual(NotificationAgent.bundleIdentifier(for: provider.rawValue), "com.openai.codex")
    }
    XCTAssertEqual(NotificationAgent.bundleIdentifier(for: Provider.gravity.rawValue), "com.google.antigravity")
    XCTAssertEqual(NotificationAgent.bundleIdentifier(for: Provider.claude.rawValue), "com.anthropic.claudefordesktop")
    XCTAssertNil(NotificationAgent.bundleIdentifier(for: "unknown"))
  }

  func testConversationLinksOnlyUseValidCodexIDs() {
    let id = "01234567-89ab-cdef-0123-456789abcdef"
    XCTAssertEqual(
      NotificationAgent.conversationURL(provider: Provider.codex.rawValue, key: id)?.absoluteString,
      "codex://threads/" + id)
    XCTAssertEqual(NotificationAgent.conversationURL(provider: Provider.mini.rawValue, key: id)?.absoluteString, "codex://threads/" + id)
    XCTAssertNil(NotificationAgent.conversationURL(provider: Provider.claude.rawValue, key: id))
    XCTAssertNil(NotificationAgent.conversationURL(provider: Provider.codex.rawValue, key: "new?prompt=x"))
    XCTAssertNil(NotificationAgent.conversationURL(provider: Provider.codex.rawValue, key: nil))
  }

  func testNotificationUsesNavigationIDWhenHistoryIDDiffers() throws {
    let session = Session(provider: .codex, key: "history", title: "Test", running: false,
      markers: ["reply"], navigationKey: "thread")
    let item = reply(session)
    let request = try XCTUnwrap(InboxNotification(unread: [item], sessions: [session],
      alerts: [Alert(reply: item, reminder: false)]).request(existing: false))
    XCTAssertEqual(request.content.userInfo[InboxNotification.sessionKey] as? String, "thread")
  }

  func testActivityConversationLinkUsesNavigationID() {
    let id = "01234567-89ab-cdef-0123-456789abcdef"
    let session = Session(provider: .codex, key: "history", title: "Test", running: false,
      markers: [], navigationKey: id)
    XCTAssertEqual(session.conversationURL?.absoluteString, "codex://threads/" + id)
    XCTAssertNil(Session(provider: .gravity, key: id, title: "Test", running: false,
      markers: []).conversationURL)
  }

}
