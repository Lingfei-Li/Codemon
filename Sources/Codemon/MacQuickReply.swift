import AppKit
import SwiftUI

extension MacReport {
  mutating func applyQuickReplyOffers(_ offers: [QuickReplyOffer]?) {
    guard let offers else { return }
    quickReplyEnabled = true
    for index in activities.indices where !activities[index].running {
      let activity = activities[index]
      if let offer = offers.first(where: { $0.sessionID == activity.id }),
        activity.replies[activity.id + "/" + offer.marker] != nil {
        activities[index].quickReplyMarker = offer.marker
      }
    }
  }
}

// Only local scanner results determine the executable, directory, thread and turn.
// An encrypted request can reference an advertised turn but cannot supply a path.
struct ReplyCandidates {
  let offers: [QuickReplyOffer]
  private let sessions: [String: Session]

  init(snapshot: Snapshot, ledger: Ledger) {
    let rows = Dictionary(snapshot.sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var eligible = [String: Session]()
    var previews = [QuickReplyOffer]()
    if snapshot.errors[.codex] == nil {
      for unread in ledger.unread.sorted(by: { $0.since > $1.since }) {
        guard let row = rows[unread.session], row.provider == .codex, !row.running,
          row.quickReplyDirectory != nil, row.quickReplyMarker == unread.marker,
          row.markers.last == unread.marker, let preview = row.preview,
          eligible[row.id] == nil else { continue }
        eligible[row.id] = row
        previews.append(QuickReplyOffer(sessionID: row.id, marker: unread.marker, preview: preview, title: row.title))
        if previews.count == 24 { break }
      }
    }
    sessions = eligible
    offers = previews
  }

  func session(for request: QuickReplyRequest) -> Session? {
    guard let row = sessions[request.sessionID], row.quickReplyMarker == request.marker else { return nil }
    return row
  }
}

@MainActor
final class MacQuickReply: ObservableObject {
  private let deviceID: String
  private let enabledKey = "quickReply.enabled"
  @Published private var key: String?
  @Published private(set) var status = ""
  private var candidates: ReplyCandidates?
  private(set) var finishedIDs: [String] = []
  private var published: [QuickReplyOffer]?
  private var nextCheck = Date.distantPast
  private var retryAfter = Date.distantPast
  private var pushRequested = false
  private var pushPending = false
  private var subscribed = false
  private var work: Task<Void, Never>?
  private var hasRunningChat = false
  private var window: ChatWindow?
  private var recentIDs = Set<String>()
  private var pendingResult: (id: String, status: QuickReplyStatus, text: String, next: QuickReplyOffer?)?
  var enabled: Bool { key != nil }

  init(deviceID: String, restore: Bool) {
    self.deviceID = deviceID
    let defaults = UserDefaults.standard
    // Keep existing pairings when upgrading from the folder-based preview.
    if defaults.string(forKey: "quickReply.project") != nil {
      defaults.set(true, forKey: enabledKey)
      defaults.removeObject(forKey: "quickReply.project")
    }
    if restore, defaults.bool(forKey: enabledKey) {
      if let saved = QuickReplyKey.load(deviceID: deviceID) {
        key = saved
      } else {
        status = "Keychain unavailable. Pair again to use Chat."
      }
    }
  }

  func enable() {
    guard CodexReplyRunner.isAvailable else {
      status = CodexReplyRunner.Failure.unavailable.localizedDescription
      return
    }
    guard !enabled, UserDefaults.standard.bool(forKey: SyncPublisher.enabledKey) else { return }
    let secret = QuickReplyKey.generate()
    do {
      try QuickReplyKey.save(secret, deviceID: deviceID)
      UserDefaults.standard.set(true, forKey: enabledKey)
      key = secret
      status = "Copy the pairing key to your iPhone."
    } catch { status = error.localizedDescription }
  }

  func copyKey() {
    guard let key else { return }
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(key, forType: .string)
    let change = board.changeCount
    status = "Key copied. Paste it on your iPhone within 2 minutes."
    Task {
      try? await Task.sleep(for: .seconds(120))
      if board.changeCount == change { board.clearContents() }
      if self.status.hasPrefix("Key copied") { self.status = "" }
    }
  }

  func revoke() {
    let oldKey = key
    key = nil
    candidates = nil
    published = nil
    finishedIDs = []
    window = nil
    recentIDs = []
    pendingResult = nil
    work?.cancel()
    work = nil
    nextCheck = .distantPast
    retryAfter = .distantPast
    if pushRequested { NSApplication.shared.unregisterForRemoteNotifications() }
    pushRequested = false
    pushPending = false
    subscribed = false
    UserDefaults.standard.removeObject(forKey: enabledKey)
    UserDefaults.standard.removeObject(forKey: "quickReply.openSessions")
    status = ""
    do { try QuickReplyKey.remove(deviceID: deviceID) }
    catch { status = error.localizedDescription }
    if let oldKey {
      Task {
        do { try await QuickReplyStore.erase(deviceID: deviceID, key: oldKey) }
        catch {
          if !enabled { status = "Access revoked locally. Couldn’t clear encrypted iCloud data." }
        }
      }
    }
  }

  func receivedChange() {
    if enabled { pushPending = true }
  }

  // Driven by the normal monitor refresh. No timer, polling or process when disabled.
  func update(snapshot: Snapshot, ledger: Ledger) -> [QuickReplyOffer]? {
    guard let key else { return nil }
    let current = ReplyCandidates(snapshot: snapshot, ledger: ledger)
    candidates = current
    if !pushRequested {
      pushRequested = true
      NSApplication.shared.registerForRemoteNotifications()
      Task {
        do {
          try await SyncStore.subscribe()
          if self.key == key { subscribed = true }
        } catch { /* The monitor refresh handles missed or unavailable push delivery. */ }
      }
    }
    let running = snapshot.sessions.contains { $0.provider == .codex && $0.running }
    if running != hasRunningChat {
      hasRunningChat = running
      pushPending = true
    }
    if work == nil, Date() >= retryAfter, pushPending || Date() >= nextCheck || published != current.offers {
      pushPending = false
      work = Task {
        defer { if self.key == key { work = nil } }
        do {
          try await flushResult(key)
          let priorIDs = recentIDs
          let focus = window
          let (retained, history) = try await Task.detached(priority: .utility) {
            let scanner = Scanner()
            let rows = try scanner.chatOffers(priorIDs)
            return (rows, focus.flatMap { try? scanner.chatWindow($0) })
          }.value
          guard self.key == key else { return }
          let tracked = Set(retained.map(\.sessionID))
          let offers = retained + current.offers.filter { !tracked.contains($0.sessionID) }
          let mailbox = try await QuickReplyStore.publish(deviceID: deviceID, key: key, offers: offers, history: history)
          guard self.key == key else { return }
          window = mailbox.window
          recentIDs = Set(mailbox.requests.map(\.sessionID))
          if let window { recentIDs.insert(window.sessionID) }
          published = current.offers
          finishedIDs = mailbox.requests.filter { $0.status == .completed || $0.status == .failed }.map(\.id)
          if status.hasPrefix("Sync failed") { status = "" }
          // Serialize turns. A request is only executed after an atomic CloudKit claim.
          var processed = false
          for queued in mailbox.requests.reversed() where queued.status == .queued && queued.afterID == nil && queued.waitingForTurn != true {
            guard self.key == key else { return }
            guard let request = try await QuickReplyStore.claim(deviceID: deviceID, key: key, id: queued.id)
              else { continue }
            guard self.key == key else { return }
            processed = true
            status = "Waiting for Codex…"
            do {
              let result = try await CodexReplyRunner.run(
                request: request, advertised: candidates?.session(for: request))
              guard self.key == key else { return }
              let next = await Task.detached(priority: .utility) {
                try? Scanner().nextOffer(after: request, result: result)
              }.value
              guard self.key == key else { return }
              pendingResult = (request.id, .completed, result, next)
            } catch {
              guard self.key == key else { return }
              let failure = error as? CodexReplyRunner.Failure ?? .failed
              pendingResult = (request.id, .failed, failure.localizedDescription, nil)
            }
            try await flushResult(key)
            guard self.key == key else { return }
            status = ""
          }
          let fallback: TimeInterval = subscribed && NSApplication.shared.isRegisteredForRemoteNotifications ? 20 : 15
          let canReceive = window != nil || running || !offers.isEmpty || mailbox.requests.contains(where: { $0.canRetry })
          nextCheck = processed || priorIDs != recentIDs || focus?.opened != window?.opened ? .distantPast
            : Date().addingTimeInterval(canReceive ? fallback : 3600)
        } catch {
          guard self.key == key else { return }
          status = "Sync failed. Retrying Chat in 30 seconds."
          retryAfter = Date().addingTimeInterval(30)
          nextCheck = retryAfter
        }
      }
    }
    return current.offers.filter { published?.contains($0) == true }
  }

  private func flushResult(_ key: String) async throws {
    guard let result = pendingResult else { return }
    try await QuickReplyStore.finish(deviceID: deviceID, key: key, id: result.id,
      status: result.status, result: result.text, next: result.next)
    if self.key == key {
      finishedIDs.insert(result.id, at: 0)
      pendingResult = nil
    }
  }
}

struct MacQuickReplySettings: View {
  @ObservedObject var replies: MacQuickReply
  @AppStorage("quickReply.openSessions") private var openSessions = false
  var changed: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("Chat", systemImage: "arrowshape.turn.up.left").font(.headline)
      if replies.enabled {
        Text("Enabled for all local Codex projects.")
        Toggle("Allow replies to open sessions", isOn: $openSessions)
        Text("When you confirm on iPhone, an open session can use its existing permissions, including file edits. Other replies stay read-only.")
        HStack {
          Button("Copy pairing key") { replies.copyKey() }
          Button("Revoke access", role: .destructive) { replies.revoke(); changed() }
        }
        Text("Keep the key private. Revoking access disconnects all paired phones.")
      } else {
        Text("Let a paired iPhone read the latest unread Codex replies and send follow-ups across all local projects. Messages are encrypted in iCloud. Replies default to read-only.")
        Button("Enable Chat") { replies.enable(); changed() }
      }
      if !replies.status.isEmpty { Text(replies.status).foregroundStyle(.secondary) }
    }
    .fixedSize(horizontal: false, vertical: true)
    .font(.caption)
    .buttonStyle(.bordered)
    .controlSize(.small)
  }
}
