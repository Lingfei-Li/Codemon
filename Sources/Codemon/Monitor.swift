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
    case .gravity: return "com.google.antigravity"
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
  // Keep previews out of the ledger and standard iCloud reports.
  var preview: String? = nil
  // Native UI thread ID can differ from the history file ID used for receipts.
  var navigationKey: String? = nil
  // Fraction of the model context window reported by the agent.
  var contextFraction: Double? = nil
  var estimatedSpendUSD: Decimal? = nil
  var spendIsPartial = false
  var questionMarker: String? = nil
  // Local only. Resolve these again before starting a follow-up.
  var quickReplyDirectory: String? = nil
  var quickReplyMarker: String? = nil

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

struct ContextAlarm {
  static let key = "contextWarningPercent"
  static let standard = 80
  static func threshold(_ defaults: UserDefaults) -> Int {
    let value = defaults.object(forKey: key) as? Int ?? standard
    return (1...100).contains(value) ? value : standard
  }

  static func exceedingSessions(_ sessions: [Session], threshold: Int) -> [Session] {
    sessions.filter { session in
      session.running && session.contextFraction.map { $0 >= Double(threshold) / 100 } == true
    }
  }

  static func exceedingCount(_ sessions: [Session], threshold: Int) -> Int {
    exceedingSessions(sessions, threshold: threshold).count
  }

  // Keep state for temporarily unavailable sessions; rearm when usage drops.
  var alerted: Set<String> = []
  mutating func update(_ sessions: [Session], threshold: Int) -> [Session] {
    var alarms = [Session]()
    for session in sessions {
      guard let fraction = session.contextFraction else { continue }
      if fraction < Double(threshold) / 100 {
        alerted.remove(session.id)
      } else if session.running && alerted.insert(session.id).inserted {
        alarms.append(session)
      }
    }
    return alarms
  }
}

enum HomeSection: String, CaseIterable, Codable {
  case usage, sessions, context, limits, activity

  var title: String {
    switch self {
    case .usage: return "System usage"
    case .sessions: return "Sessions"
    case .context: return "Large Context Window"
    case .limits: return "Agent limits"
    case .activity: return "Activity"
    }
  }
}

struct HomeLayout: Codable, Equatable {
  static let key = "dashboardHomeLayout"
  static let heights = [60, 80, 100, 120, 150, 180, 220, 260, 320, 400, 500, 600]
  static let panelHeights = [400, 500, 550, 600, 650, 700, 750, 800, 900, 1000]
  var panelHeight: Int? = 650

  func resolvedHeight(content: CGFloat, screen: CGFloat) -> CGFloat {
    let requested = panelHeight.map { CGFloat($0) } ?? ceil(content)
    return min(max(1, screen - 40), max(160, requested))
  }
  private(set) var order = HomeSection.allCases
  var hidden: Set<HomeSection> = []
  var heights: [HomeSection: Int] = [:]

  var visible: [HomeSection] { order.filter { !hidden.contains($0) } }

  mutating func move(_ section: HomeSection, by offset: Int) {
    guard let index = order.firstIndex(of: section), order.indices.contains(index + offset) else { return }
    order.swapAt(index, index + offset)
  }

  func save(to defaults: UserDefaults) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
  }

  static func load(from defaults: UserDefaults) -> Self {
    guard let data = defaults.data(forKey: key),
      var layout = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
    var seen = Set<HomeSection>()
    layout.order = (layout.order + HomeSection.allCases).filter { seen.insert($0).inserted }
    layout.heights = layout.heights.filter { Self.heights.contains($0.value) }
    if let height = layout.panelHeight, !panelHeights.contains(height) { layout.panelHeight = Self().panelHeight }
    return layout
  }
}
