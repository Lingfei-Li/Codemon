import Foundation

enum Provider: String, Codable, CaseIterable {
  case codex = "Codex"
  case mini = "Codex · Mac mini"
  case cloud = "Codex · Cloud"
  var nativeReceipts: Bool { self == .codex || self == .mini || self == .cloud }
  case gravity = "Antigravity"
  case claude = "Claude"
}


// Bundle identifiers for the desktop applications that own each provider.
enum NotificationAgent {
  static func conversationURL(provider: String, key: String?) -> URL? {
    // Codex resolves the host for a known thread from its own thread catalog.
    guard (provider == Provider.codex.rawValue || provider == Provider.mini.rawValue), let key,
      UUID(uuidString: key) != nil else { return nil }
    return URL(string: "codex://threads/\(key)")
  }

  static func bundleIdentifier(for rawProvider: String) -> String? {
    guard let provider = Provider(rawValue: rawProvider) else { return nil }
    switch provider {
    case .codex, .mini, .cloud: return "com.openai.codex"
    case .gravity: return "com.google.GeminiMacOS"
    case .claude: return "com.anthropic.claudefordesktop"
    }
  }
}

struct Session: Identifiable {
  let provider: Provider
  let key: String
  let title: String
  let running: Bool
  // Native unread IDs for Codex, latest completed turn marker otherwise.
  let markers: [String]
  var receiptsUnavailable = false
  // Only the activity panel uses this text. Never add it to the ledger or sync payload.
  var preview: String? = nil
  // Native UI thread ID can differ from the history file ID used for receipts.
  var navigationKey: String? = nil

  static func excerpt(_ text: String?) -> String? {
    guard let text else { return nil }
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { return nil }
    return clean.count > 1600 ? String(clean.prefix(1600)) + "…" : clean
  }
  var id: String { provider.rawValue + "/" + key }
  var conversationURL: URL? {
    NotificationAgent.conversationURL(provider: provider.rawValue, key: navigationKey ?? key)
  }
}

struct Snapshot {
  var sessions = [Session]()
  var errors = [Provider: String]()
}

struct Reply: Identifiable, Codable {
  let session: String
  let marker: String
  let since: Date
  var reminded = false
  var id: String { session + "/" + marker }
}

struct Alert {
  let reply: Reply
  let reminder: Bool
}

struct Ledger: Codable {
  var initialized = Set<Provider>()
  var seen = [String: [String]]()
  var unread = [Reply]()

  mutating func update(_ snapshot: Snapshot, at now: Date) -> [Alert] {
    var alerts = [Alert]()
    let sessions = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.id, $0) })
    var ready = Set(Provider.allCases.filter { snapshot.errors[$0] == nil })
    if snapshot.sessions.contains(where: { $0.receiptsUnavailable }) { ready.remove(.cloud) }
    func available(_ id: String) -> Bool {
      ready.contains { id.hasPrefix($0.rawValue + "/") }
    }
    unread.removeAll { item in
      guard available(item.session) else { return false }
      guard let row = sessions[item.session] else { return true }
      return row.provider.nativeReceipts && !row.markers.contains(item.marker)
    }
    seen = seen.filter { sessions[$0.key] != nil || !available($0.key) }
    for row in snapshot.sessions where ready.contains(row.provider) {
      let live = initialized.contains(row.provider)
      if live || row.provider.nativeReceipts {
        for marker in row.markers where !(seen[row.id] ?? []).contains(marker) {
          let item = Reply(session: row.id, marker: marker, since: now)
          unread.append(item)
          if live { alerts.append(Alert(reply: item, reminder: false)) }
        }
      }
      if row.provider.nativeReceipts || !row.markers.isEmpty { seen[row.id] = row.markers }
    }
    initialized.formUnion(ready)
    for i in unread.indices
    where !unread[i].reminded && available(unread[i].session)
      && now.timeIntervalSince(unread[i].since) >= 300
    {
      unread[i].reminded = true
      alerts.append(Alert(reply: unread[i], reminder: true))
    }
    return alerts
  }
}
