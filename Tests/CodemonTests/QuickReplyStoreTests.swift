import XCTest
@testable import Codemon

private final class ReplyBackend: SyncRecordBackend {
  var data: Data?
  var writes = 0
  var otherWriterWins = false
  var recordName = ""
  var now = Date(timeIntervalSince1970: 1_700_000_000)

  func accountToken() async throws -> String { "test" }
  func subscribe(accountToken: String) async throws {}
  func fetchRecord() async throws -> SyncStoredRecord? {
    data.map { SyncStoredRecord(data: $0, token: nil) }
  }

  func saveRecord(_ record: SyncStoredRecord) async throws -> SyncStoredRecord {
    data = record.data
    if otherWriterWins {
      otherWriterWins = false
      throw SyncBackendFailure.conflict(serverRecord: record)
    }
    writes += 1
    return record
  }
}

final class QuickReplyStoreTests: XCTestCase {
  private let key = Data(repeating: 77, count: 32).base64EncodedString()
  private let offer = QuickReplyOffer(
    sessionID: "Codex/test-thread", marker: "turn-id", preview: "private preview")
  private let backend = ReplyBackend()

  private func engine(_ device: String = "mac") throws -> QuickReplyEngine {
    try QuickReplyEngine(deviceID: device, key: key, clock: { self.backend.now }) {
      self.backend.recordName = $0
      return self.backend
    }
  }

  func testEncryptedRoundTripAndIdempotence() async throws {
    let mac = try engine()
    let phone = try engine()
    _ = try await mac.publish(offers: [offer])
    _ = try await mac.publish(offers: [offer])
    XCTAssertEqual(backend.writes, 1)
    XCTAssertNotEqual(backend.recordName, SyncStore.recordName)
    let response = try await phone.send(offer: offer, prompt: "private prompt")
    let duplicate = try await phone.send(offer: offer, prompt: "private prompt")
    XCTAssertEqual(response.id, duplicate.id)
    XCTAssertEqual(backend.writes, 2)
    let claimed = try await mac.claim(id: response.id)
    XCTAssertEqual(claimed?.status, .running)
    let secondClaim = try await mac.claim(id: response.id)
    XCTAssertNil(secondClaim)
    _ = try await mac.publish(offers: [])
    try await mac.finish(id: response.id, status: .completed, result: "private answer")
    let mailbox = try await phone.fetch()
    XCTAssertEqual(mailbox.requests.first?.result, "private answer")
    XCTAssertEqual(mailbox.requests.first?.status, .completed)
    let raw = try XCTUnwrap(backend.data)
    for text in ["private preview", "private prompt", "private answer", offer.sessionID] {
      XCTAssertNil(raw.range(of: Data(text.utf8)))
    }
    backend.now.addTimeInterval(86401)
    let expired = try await mac.publish(offers: [])
    XCTAssertTrue(expired.requests.isEmpty)
  }

  func testConcurrentClaimDoesNotLaunchTwice() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let request = try await store.send(offer: offer, prompt: "Explain")
    backend.otherWriterWins = true
    let losingClaim = try await store.claim(id: request.id)
    XCTAssertNil(losingClaim)
    let mailbox = try await store.fetch()
    XCTAssertEqual(mailbox.requests.first?.status, .running)
    backend.now.addTimeInterval(1800)
    let expired = try await store.publish(offers: [offer])
    XCTAssertEqual(expired.requests.first?.status, .failed)
  }

  func testReadReceiptDoesNotCancelAnAlreadyQueuedRequest() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let request = try await store.send(offer: offer, prompt: "Explain")
    backend.now.addTimeInterval(300)
    let expired = try await store.claim(id: request.id)
    XCTAssertNil(expired)
    let another = QuickReplyOffer(sessionID: offer.sessionID, marker: "turn2", preview: "new")
    _ = try await store.publish(offers: [another])
    let next = try await store.send(offer: another, prompt: "Next")
    _ = try await store.publish(offers: [])
    let claimed = try await store.claim(id: next.id)
    XCTAssertEqual(claimed?.status, .running)
    let mailbox = try await store.fetch()
    XCTAssertEqual(mailbox.requests.map(\.status), [.running, .failed])
  }

  func testRetryOnlyBeforeClaimAndOnlyOnce() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let request = try await store.send(offer: offer, prompt: "Explain")
    backend.now.addTimeInterval(301)
    let retried = try await store.retry(id: request.id)
    XCTAssertNotEqual(retried.id, request.id)
    XCTAssertEqual(retried.marker, request.marker)
    XCTAssertEqual(retried.prompt, request.prompt)
    do {
      _ = try await store.retry(id: request.id)
      XCTFail("Double retry")
    } catch QuickReplyError.stale {}
    _ = try await store.claim(id: retried.id)
    try await store.finish(id: retried.id, status: .failed, result: "CLI failure")
    do {
      _ = try await store.retry(id: retried.id)
      XCTFail("May already have been delivered")
    } catch QuickReplyError.stale {}
  }

  func testOpenSessionPermissionRequiresExplicitRetry() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let first = try await store.send(offer: offer, prompt: "Explain")
    XCTAssertNil(first.allowOpenSession)
    _ = try await store.claim(id: first.id)
    try await store.finish(id: first.id, status: .failed, result: QuickReplyRequest.openThreadMessage)
    let next = try await store.retry(id: first.id, allowOpenSession: true)
    let claimed = try await store.claim(id: next.id)
    XCTAssertEqual(claimed?.allowOpenSession, true)
    XCTAssertEqual(claimed?.prompt, first.prompt)
    XCTAssertEqual(claimed?.marker, first.marker)
    XCTAssertNotEqual(next.id, first.id)
  }

  func testValidationAndPreviewLimit() async throws {
    let store = try engine()
    let large = QuickReplyOffer(
      sessionID: "Codex/other", marker: "b", preview: String(repeating: "好", count: 1800))
    let mailbox = try await store.publish(offers: [offer, large])
    XCTAssertEqual(mailbox.offers.last?.preview.count, 1600)
    for prompt in [" \n", String(repeating: "a", count: 4001)] {
      do {
        _ = try await store.send(offer: offer, prompt: prompt)
        XCTFail("Invalid prompt was accepted")
      } catch QuickReplyError.invalidPrompt {}
    }
    do {
      _ = try await store.send(offer: large, prompt: "Changed preview")
      XCTFail("Stale preview was accepted")
    } catch QuickReplyError.stale {}
    _ = try await store.send(offer: offer, prompt: "First prompt")
    do {
      _ = try await store.send(offer: offer, prompt: "Another prompt")
      XCTFail("Second prompt for the same marker was accepted")
    } catch QuickReplyError.duplicate {}
  }

  func testBindingAndRevocation() async throws {
    let store = try engine()
    let record = backend.recordName
    _ = try await store.publish(offers: [offer])
    let other = try engine("other-device")
    XCTAssertNotEqual(record, backend.recordName)
    do {
      _ = try await other.fetch()
      XCTFail("Mailbox was accepted for another Mac")
    } catch {}
    try await store.erase()
    do {
      _ = try await store.publish(offers: [offer])
      XCTFail("Revoked pairing was reactivated")
    } catch QuickReplyError.unavailable {}
  }
}

extension QuickReplyStoreTests {
  func testChatQueuesInOrderAndContinuesAfterRead() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let first = try await store.send(offer: offer, prompt: "First")
    let pending = try await store.fetch()
    let target = try XCTUnwrap(pending.destination(for: offer.sessionID))
    let second = try await store.send(offer: target, prompt: "Second")
    let early = try await store.claim(id: second.id)
    XCTAssertNil(early)
    _ = try await store.claim(id: first.id)
    backend.now.addTimeInterval(301)
    let answer = QuickReplyOffer(sessionID: offer.sessionID, marker: "two", preview: "Answer")
    try await store.finish(id: first.id, status: .completed, result: answer.preview, next: answer)
    let claimed = try await store.claim(id: second.id)
    XCTAssertEqual(claimed?.marker, "two")
    XCTAssertNil(claimed?.allowOpenSession)
    _ = try await store.publish(offers: [])
    let next = QuickReplyOffer(sessionID: offer.sessionID, marker: "three", preview: "Next")
    try await store.finish(id: second.id, status: .completed, result: next.preview, next: next)
    let history = try await store.fetch()
    XCTAssertEqual(history.threadIDs, [offer.sessionID])
    XCTAssertEqual(history.destination(for: offer.sessionID), next)
    XCTAssertEqual(history.requests.map(\.prompt), ["Second", "First"])
  }

  func testChatCancelsDescendantsWithoutVerifiedAnswer() async throws {
    for status in [QuickReplyStatus.failed, .completed] {
      let store = try engine()
      backend.data = nil
      _ = try await store.publish(offers: [offer])
      let first = try await store.send(offer: offer, prompt: "First")
      for prompt in ["Second", "Third"] {
        let box = try await store.fetch()
        _ = try await store.send(offer: XCTUnwrap(box.destination(for: offer.sessionID)), prompt: prompt)
      }
      _ = try await store.claim(id: first.id)
      try await store.finish(id: first.id, status: status, result: "Unknown")
      let box = try await store.fetch()
      XCTAssertEqual(box.requests.map(\.status), [.failed, .failed, status])
      XCTAssertNil(box.destination(for: offer.sessionID))
    }
  }
}

extension QuickReplyStoreTests {
  func testConfirmedNonDeliveryAllowsNewDraftOnSameTurn() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [offer])
    let first = try await store.send(offer: offer, prompt: "First")
    _ = try await store.claim(id: first.id)
    try await store.finish(id: first.id, status: .failed, result: QuickReplyRequest.openThreadMessage)
    let box = try await store.fetch()
    let target = try XCTUnwrap(box.destination(for: offer.sessionID))
    let replacement = try await store.send(offer: target, prompt: "New", allowOpenSession: true)
    XCTAssertEqual(replacement.marker, offer.marker)
    XCTAssertEqual(replacement.allowOpenSession, true)
    do {
      _ = try await store.retry(id: first.id)
      XCTFail("Replaced failure must not be retried")
    } catch QuickReplyError.stale {}
  }
}

extension QuickReplyStoreTests {
  func testRunningActivityWaitsForExactTurnAndExpiresTranscript() async throws {
    for marker in ["live", "changed"] {
      backend.data = nil
      let store = try engine()
      let id = "Codex/" + UUID().uuidString
      _ = try await store.publish(offers: [])
      let opened = try await store.openChat(id)
      var history = try XCTUnwrap(opened.window)
      history.turns = [ChatTurn(id: "live", prompt: "secret", answer: "", running: true)]
      let box = try await store.publish(offers: [], history: history)
      let target = try XCTUnwrap(box.destination(for: id))
      let first = try await store.send(offer: target, prompt: "Next")
      let early = try await store.claim(id: first.id)
      XCTAssertNil(early)
      XCTAssertNil(backend.data?.range(of: Data("secret".utf8)))
      let finished = QuickReplyOffer(sessionID: id, marker: marker, preview: "Done")
      history.turns = [ChatTurn(id: marker, prompt: "secret", answer: "Done", running: false)]
      let published = try await store.publish(offers: [finished], history: history)
      let claimed = try await store.claim(id: first.id)
      XCTAssertEqual(claimed?.marker, marker == "live" ? marker : nil)
      XCTAssertEqual(published.requests.first?.status, marker == "live" ? .queued : .failed)
      backend.now.addTimeInterval(601)
      let expired = try await store.fetch()
      XCTAssertNil(expired.window)
    }
  }

  func testSwitchingActivitiesRejectsStaleTranscript() async throws {
    let store = try engine()
    _ = try await store.publish(offers: [])
    let original = try await store.openChat("Codex/" + UUID().uuidString)
    let id = "Codex/" + UUID().uuidString
    _ = try await store.openChat(id)
    let box = try await store.publish(offers: [], history: original.window)
    XCTAssertEqual(box.window?.sessionID, id)
    XCTAssertNil(box.window?.turns)
  }
}
