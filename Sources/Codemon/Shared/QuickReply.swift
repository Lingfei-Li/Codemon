import CryptoKit
import Foundation

struct QuickReplyOffer: Codable, Equatable {
  let sessionID: String
  let marker: String
  let preview: String
  var title: String? = nil
}

struct ChatTurn: Codable, Equatable, Identifiable {
  let id: String
  let prompt: String
  let answer: String
  let running: Bool
}

struct ChatWindow: Codable, Equatable {
  let sessionID: String
  let opened: Date
  var turns: [ChatTurn]?
}

enum QuickReplyStatus: String, Codable {
  case queued, running, completed, failed
}

struct QuickReplyRequest: Codable, Equatable, Identifiable {
  let id: String
  let sessionID: String
  var marker: String
  let prompt: String
  let created: Date
  var status: QuickReplyStatus
  var result: String?
  var title: String? = nil
  var afterID: String? = nil
  var answerID: String? = nil
  var waitingForTurn: Bool? = nil
  var readyAt: Date? = nil
  var isPending: Bool { status == .queued || status == .running }

  static let openThreadMessage = "Codex Desktop has this thread open. Close the thread and retry, or send through the open session with its existing permissions."
  // Earlier builds did not distinguish a writer conflict from other CLI failures.
  // An explicit retry is still subject to the exact last-turn check on the Mac.
  static let legacyFailure = "Codex could not return a reply. Check the conversation and CLI sign-in on your Mac."
  var allowOpenSession: Bool? = nil
  var expiredBeforeClaim: Bool? = nil
  var canRetry: Bool {
    status == .failed && (expiredBeforeClaim == true || result == Self.openThreadMessage ||
      result == Self.legacyFailure ||
      result == "Reply expired or the conversation changed before delivery.")
  }

  fileprivate func matches(_ offer: QuickReplyOffer) -> Bool {
    sessionID == offer.sessionID && marker == offer.marker
  }
}

enum QuickReplyError: LocalizedError, Equatable {
  case unavailable, stale, duplicate, invalidPrompt, full

  var errorDescription: String? {
    switch self {
    case .unavailable: return "Check the pairing key and make sure Chat is enabled on the Mac."
    case .stale: return "This conversation has changed. Refresh before replying."
    case .duplicate: return "A reply was already sent for this message."
    case .invalidPrompt: return "Enter a message of up to 4,000 characters."
    case .full: return "Too many pending replies. Wait for the Mac to process them."
    }
  }
}

struct QuickReplyMailbox: Codable, Equatable {
  var offers: [QuickReplyOffer] = []
  var window: ChatWindow?
  var requests: [QuickReplyRequest] = []
  // Keep a tombstone so a conflicting publish cannot resurrect a revoked key.
  fileprivate var revoked = false

  // Newest first, preserving the mailbox order even when clocks disagree.
  var threadIDs: [String] {
    var seen = Set<String>()
    return (requests.map(\.sessionID) + offers.map(\.sessionID)).filter { seen.insert($0).inserted }
  }

  func title(for id: String) -> String {
    offers.first { $0.sessionID == id }?.title ??
      requests.first { $0.sessionID == id && $0.title != nil }?.title ??
      "Codex · " + String(id.suffix(6))
  }

  func destination(for id: String) -> QuickReplyOffer? {
    if let tail = requests.first(where: { $0.sessionID == id && $0.isPending }) {
      return QuickReplyOffer(sessionID: id, marker: "after/" + tail.id, preview: "", title: tail.title)
    }
    if window?.sessionID == id, let turn = window?.turns?.last, turn.running {
      return QuickReplyOffer(sessionID: id, marker: turn.id, preview: "")
    }
    guard let offer = offers.first(where: { $0.sessionID == id }) else { return nil }
    guard let previous = requests.first(where: { $0.matches(offer) }) else { return offer }
    // Only a confirmed non-delivery can be replaced. Bind the new draft to that failure.
    guard previous.status == .failed, previous.expiredBeforeClaim == true ||
      previous.result == QuickReplyRequest.openThreadMessage else { return nil }
    return QuickReplyOffer(sessionID: id, marker: "replace/" + previous.id,
      preview: offer.preview, title: offer.title)
  }

  fileprivate mutating func expire(at now: Date) {
    if let window, !(-60..<600).contains(now.timeIntervalSince(window.opened)) { self.window = nil }
    requests.removeAll { now.timeIntervalSince($0.created) >= 86400 }
    for index in requests.indices.reversed() {
      let age = now.timeIntervalSince(requests[index].readyAt ?? requests[index].created)
      switch requests[index].status {
      case .queued where requests[index].afterID != nil:
        let parent = requests[index].afterID
        if !requests.contains(where: { $0.id == parent && $0.isPending }) {
          requests[index].status = .failed
          requests[index].result = "Not sent because the preceding message didn’t complete."
        }
      case .queued where age < -60 || age >= 300:
        requests[index].status = .failed
        requests[index].expiredBeforeClaim = true
        requests[index].result = "The Mac didn’t pick up this reply within five minutes."
      case .running where age >= 1800:
        requests[index].status = .failed
        requests[index].result = "The Mac did not confirm completion. Check Codex before retrying."
      default: break
      }
    }
  }

  fileprivate mutating func enqueue(
    offer: QuickReplyOffer, prompt: String, allowOpenSession: Bool = false, at now: Date
  ) throws -> QuickReplyRequest {
    guard prompt.utf8.count <= 16384, prompt.count <= 4000,
      !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      try SyncCoding.encode(prompt).count <= 25_000
    else { throw QuickReplyError.invalidPrompt }
    if let previous = requests.first(where: { $0.matches(offer) }) {
      guard previous.prompt == prompt else { throw QuickReplyError.duplicate }
      return previous
    }
    guard destination(for: offer.sessionID) == offer else { throw QuickReplyError.stale }
    var marker = offer.marker
    if let failed = requests.firstIndex(where: {
      $0.sessionID == offer.sessionID && "replace/" + $0.id == offer.marker && $0.canRetry
    }) {
      marker = requests.remove(at: failed).marker
    }
    let parent = requests.first { $0.sessionID == offer.sessionID && $0.isPending }
    // Bound the record even when every prompt, result and preview needs JSON escaping.
    if requests.count >= 10 {
      guard let discard = requests.lastIndex(where: { request in
        (request.status == .completed || request.status == .failed)
          && !offers.contains(where: request.matches)
      }) else { throw QuickReplyError.full }
      requests.remove(at: discard)
    }
    let request = QuickReplyRequest(
      id: UUID().uuidString, sessionID: offer.sessionID, marker: marker, prompt: prompt,
      created: now, status: .queued, title: offer.title, afterID: parent?.id,
      waitingForTurn: window?.sessionID == offer.sessionID && window?.turns?.last?.running == true &&
        window?.turns?.last?.id == marker ? true : nil,
      allowOpenSession: allowOpenSession ? true : nil)
    requests.insert(request, at: 0)
    return request
  }
}

// One private CloudKit record per Mac and pairing key. The dashboard and widget
// never carry prompts, previews, results or key material.
struct QuickReplyEngine {
  static let recordPrefix = "reply-v1-"
  private let backend: SyncRecordBackend
  private let key: SymmetricKey
  private let context: Data
  private let clock: () -> Date

  init(
    deviceID: String, key: String, clock: @escaping () -> Date = Date.init,
    backend: (String) throws -> SyncRecordBackend
  ) throws {
    guard !deviceID.isEmpty, let bytes = Data(base64Encoded: key), bytes.count == 32 else {
      throw QuickReplyError.unavailable
    }
    let context = Data("codemon-quick-reply-v1/\(deviceID)".utf8)
    let digest = SHA256.hash(data: context + bytes).map { String(format: "%02x", $0) }.joined()
    self.backend = try backend(Self.recordPrefix + digest)
    self.context = context
    self.key = SymmetricKey(data: bytes)
    self.clock = clock
  }

  private func transact<T>(
    create: Bool = false, readOnly: Bool = false,
    _ change: (inout QuickReplyMailbox, Date) throws -> T
  ) async throws -> T {
    try await SyncRecordEngine.transact(backend: backend) { data in
      let previous: QuickReplyMailbox?
      if let data {
        let sealed = try AES.GCM.SealedBox(combined: data)
        let plaintext = try AES.GCM.open(sealed, using: key, authenticating: context)
        previous = try SyncCoding.decode(QuickReplyMailbox.self, from: plaintext)
        guard previous?.revoked == false else { throw QuickReplyError.unavailable }
      } else {
        guard create else { throw QuickReplyError.unavailable }
        previous = nil
      }
      let now = clock()
      var mailbox = previous ?? QuickReplyMailbox()
      mailbox.expire(at: now)
      let result = try change(&mailbox, now)
      guard !readOnly, mailbox != previous else { return (nil, result) }
      let plaintext = try SyncCoding.encode(mailbox)
      guard plaintext.count <= 900_000 else { throw QuickReplyError.full }
      let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: context)
      guard let encrypted = sealed.combined else { throw SyncError.corruptPayload }
      return (encrypted, result)
    }
  }

  func fetch() async throws -> QuickReplyMailbox {
    try await transact(readOnly: true) { mailbox, _ in mailbox }
  }

  func erase() async throws {
    try await transact(create: true) { mailbox, _ in mailbox = QuickReplyMailbox(revoked: true) }
  }

  func openChat(_ id: String) async throws -> QuickReplyMailbox {
    try await transact { mailbox, now in
      guard id.hasPrefix("Codex/"), UUID(uuidString: String(id.dropFirst(6))) != nil else {
        throw QuickReplyError.stale
      }
      let turns = mailbox.window?.sessionID == id ? mailbox.window?.turns : nil
      mailbox.window = ChatWindow(sessionID: id, opened: now, turns: turns)
      return mailbox
    }
  }

  func publish(offers: [QuickReplyOffer], history: ChatWindow? = nil) async throws -> QuickReplyMailbox {
    let bounded = offers.prefix(24).compactMap { offer -> QuickReplyOffer? in
      guard !offer.sessionID.isEmpty, !offer.marker.isEmpty,
        offer.sessionID.utf8.count <= 256, offer.marker.utf8.count <= 256 else { return nil }
      return QuickReplyOffer(
        sessionID: offer.sessionID, marker: offer.marker,
        preview: Self.excerpt(offer.preview, limit: 1600), title: offer.title.map { Self.excerpt($0, limit: 160) })
    }
    return try await transact(create: true) { mailbox, now in
      mailbox.offers = bounded
      if let history, history.sessionID == mailbox.window?.sessionID,
        history.opened == mailbox.window?.opened {
        mailbox.window = history
      }
      for i in mailbox.requests.indices where mailbox.requests[i].waitingForTurn == true &&
        mailbox.requests[i].status == .queued {
        if let offer = bounded.first(where: { $0.sessionID == mailbox.requests[i].sessionID }) {
          if offer.marker == mailbox.requests[i].marker {
            mailbox.requests[i].waitingForTurn = nil
            mailbox.requests[i].readyAt = now
          } else {
            mailbox.requests[i].status = .failed
            mailbox.requests[i].result = "Conversation changed. Please send again."
          }
        }
      }
      mailbox.expire(at: now)
      return mailbox
    }
  }

  func send(offer: QuickReplyOffer, prompt: String, allowOpenSession: Bool = false) async throws -> QuickReplyRequest {
    try await transact { mailbox, now in try mailbox.enqueue(offer: offer, prompt: prompt, allowOpenSession: allowOpenSession, at: now) }
  }

  func retry(id: String, allowOpenSession: Bool = false) async throws -> QuickReplyRequest {
    try await transact { mailbox, now in
      guard let index = mailbox.requests.firstIndex(where: { $0.id == id && $0.canRetry })
      else { throw QuickReplyError.stale }
      let old = mailbox.requests.remove(at: index)
      let request = QuickReplyRequest(id: UUID().uuidString, sessionID: old.sessionID,
        marker: old.marker, prompt: old.prompt, created: now, status: .queued, title: old.title,
        allowOpenSession: allowOpenSession ? true : nil)
      mailbox.requests.insert(request, at: 0)
      return request
    }
  }

  func claim(id: String) async throws -> QuickReplyRequest? {
    // Only the writer that wins CloudKit's version check may start the turn.
    try await transact { mailbox, _ in
      guard let i = mailbox.requests.firstIndex(where: { $0.id == id && $0.status == .queued && $0.afterID == nil && $0.waitingForTurn != true })
      else { return nil }
      mailbox.requests[i].status = .running
      return mailbox.requests[i]
    }
  }

  func finish(id: String, status: QuickReplyStatus, result: String, next: QuickReplyOffer? = nil) async throws {
    guard status == .completed || status == .failed else { throw QuickReplyError.stale }
    try await transact { mailbox, now in
      guard let i = mailbox.requests.firstIndex(where: { $0.id == id && $0.status == .running })
      else { return }
      mailbox.requests[i].status = status
      mailbox.requests[i].result = Self.excerpt(result, limit: 4000)
      // A queued follow-up may only advance to the exact answer to its parent.
      // A later desktop turn must never silently become the target.
      if status == .completed, let next, next.sessionID == mailbox.requests[i].sessionID,
        next.marker != mailbox.requests[i].marker {
        mailbox.requests[i].answerID = next.marker
        mailbox.offers.removeAll { $0.sessionID == next.sessionID }
        mailbox.offers.insert(QuickReplyOffer(sessionID: next.sessionID, marker: next.marker,
          preview: Self.excerpt(next.preview, limit: 1600), title: next.title.map { Self.excerpt($0, limit: 160) }), at: 0)
        mailbox.offers = Array(mailbox.offers.prefix(24))
        if let child = mailbox.requests.firstIndex(where: { $0.afterID == id && $0.sessionID == next.sessionID && $0.status == .queued }) {
          mailbox.requests[child].afterID = nil
          mailbox.requests[child].readyAt = now
          mailbox.requests[child].marker = next.marker
        }
      }
      mailbox.expire(at: now)
    }
  }

  // The byte bound also covers arbitrarily long grapheme clusters.
  static func excerpt(_ text: String, limit: Int) -> String {
    let prefix = String(decoding: text.utf8.prefix(limit * 4), as: UTF8.self)
    var slice = prefix.prefix(limit)
    while (try? SyncCoding.encode(String(slice)).count) ?? Int.max > limit * 6 + 2 {
      slice = slice.dropLast(max(1, slice.count / 4))
    }
    return slice.utf8.count < text.utf8.count ? String(slice.prefix(limit - 1)) + "…" : String(slice)
  }
}

enum QuickReplyStore {
  private static func engine(_ deviceID: String, _ key: String) throws -> QuickReplyEngine {
    try QuickReplyEngine(deviceID: deviceID, key: key) { name in
      #if CLOUDKIT_BUILD
        return CloudKitRecordBackend(recordName: name)
      #else
        throw SyncError.notConfigured
      #endif
    }
  }

  static func fetch(deviceID: String, key: String) async throws -> QuickReplyMailbox {
    try await engine(deviceID, key).fetch()
  }

  static func erase(deviceID: String, key: String) async throws {
    try await engine(deviceID, key).erase()
  }

  static func openChat(deviceID: String, key: String, id: String) async throws -> QuickReplyMailbox {
    try await engine(deviceID, key).openChat(id)
  }

  @discardableResult
  static func publish(deviceID: String, key: String, offers: [QuickReplyOffer], history: ChatWindow? = nil) async throws
    -> QuickReplyMailbox
  {
    try await engine(deviceID, key).publish(offers: offers, history: history)
  }

  static func send(deviceID: String, key: String, offer: QuickReplyOffer, prompt: String, allowOpenSession: Bool = false) async throws
    -> QuickReplyRequest
  {
    try await engine(deviceID, key).send(offer: offer, prompt: prompt, allowOpenSession: allowOpenSession)
  }

  static func retry(deviceID: String, key: String, id: String, allowOpenSession: Bool = false) async throws -> QuickReplyRequest {
    try await engine(deviceID, key).retry(id: id, allowOpenSession: allowOpenSession)
  }

  static func claim(deviceID: String, key: String, id: String) async throws -> QuickReplyRequest? {
    try await engine(deviceID, key).claim(id: id)
  }

  static func finish(
    deviceID: String, key: String, id: String, status: QuickReplyStatus, result: String, next: QuickReplyOffer? = nil
  ) async throws {
    try await engine(deviceID, key).finish(id: id, status: status, result: result, next: next)
  }
}
