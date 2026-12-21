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
    XCTAssertTrue(first.content.title.contains("Mac mini"))
    XCTAssertTrue(first.content.title.contains("2 unread"))
    let reminder = InboxNotification(
      unread: [a, b], sessions: [local, remote], alerts: [Alert(reply: a, reminder: true)])
    let next = try XCTUnwrap(reminder.request(existing: true))
    XCTAssertEqual(next.identifier, first.identifier)
    XCTAssertEqual(next.content.threadIdentifier, first.content.threadIdentifier)
    XCTAssertEqual(next.content.body, "Build app")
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
}
