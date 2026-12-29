import AppKit
import SwiftUI
import UserNotifications
#if CLOUDKIT_BUILD
import CloudKit
#endif
#if canImport(Sparkle)
import Sparkle

@MainActor
final class AppUpdater {
  static let shared = AppUpdater()
  let controller: SPUStandardUpdaterController?
  private init() {
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    if let data = Data(base64Encoded: key), data.count == 32 {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    } else {
      controller = nil
    }
  }
}
#endif

// The MCP transport is line-delimited JSON-RPC over stdin/stdout. It runs before
// the application is initialized and only exposes the settings below.
enum SettingsMCP {
  static let domain = "com.lingfei-li.Codemon"
  static let changed = Notification.Name("com.lingfei-li.Codemon.settingsChanged")
  static let appearances = AppearanceCatalog.all.map(\.id)

  static func settings(_ defaults: UserDefaults) -> [String: Any] {
    ["newAlerts": defaults.object(forKey: "newAlerts") as? Bool ?? true,
     "reminders": defaults.object(forKey: "reminders") as? Bool ?? true,
     "appearance": AppearanceCatalog.normalizedID(for: defaults.string(forKey: AppearanceStorage.key)),
     "availableAppearances": appearances,
     "icloudSync": defaults.bool(forKey: SyncPublisher.enabledKey),
     "icloudSyncAvailable": SyncStore.isLiveCloudKitAvailable,
     "networkMonitoring": defaults.bool(forKey: "networkMonitoring"),
     "cpuWarningPercent": WarningThresholds.load(from: defaults).cpu,
     "ramWarningPercent": WarningThresholds.load(from: defaults).ram,
     "ssdWarningPercent": WarningThresholds.load(from: defaults).ssd,
     "contextWarningPercent": ContextAlarm.threshold(defaults)]
  }

  // Validate the entire request before writing any settings.
  static func update(_ args: [String: Any], defaults: UserDefaults, syncAvailable: Bool, notify: Bool = true) -> String? {
    guard !args.isEmpty else { return "Provide at least one setting." }
    var changes: [String: Any] = [:]
    var thresholds = WarningThresholds.load(from: defaults)
    var thresholdsChanged = false
    for (key, value) in args {
      switch key {
      case "newAlerts", "reminders", "icloudSync", "networkMonitoring":
        guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(), let enabled = value as? Bool else {
          return "\(key) must be a boolean; no changes were made."
        }
        if key == "icloudSync", enabled, !syncAvailable {
          return "iCloud sync is unavailable in this build; no changes were made."
        }
        changes[key] = enabled
      case "appearance":
        guard let style = value as? String, appearances.contains(style) else {
          return "Unknown appearance; no changes were made."
        }
        changes[AppearanceStorage.key] = style
      case "cpuWarningPercent", "ramWarningPercent", "ssdWarningPercent", "contextWarningPercent":
        guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          number.doubleValue.rounded() == number.doubleValue,
          (1...100).contains(number.doubleValue) else {
          return "\(key) must be a whole number from 1 to 100; no changes were made."
        }
        if key == "contextWarningPercent" {
          changes[ContextAlarm.key] = number.intValue
          continue
        }
        switch key {
        case "cpuWarningPercent": thresholds.cpu = number.intValue
        case "ramWarningPercent": thresholds.ram = number.intValue
        default: thresholds.ssd = number.intValue
        }
        thresholdsChanged = true
      default: return "Unknown setting \(key); no changes were made."
      }
    }
    if thresholdsChanged {
      changes["resourceWarningPercent"] = ["cpu": thresholds.cpu, "ram": thresholds.ram, "ssd": thresholds.ssd]
    }
    for (key, value) in changes { defaults.set(value, forKey: key) }
    defaults.synchronize()
    if notify {
      DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: changes, deliverImmediately: true)
    }
    return nil
  }

  static func run() {
    let defaults = Bundle.main.bundleIdentifier == domain
      ? UserDefaults.standard : UserDefaults(suiteName: domain)!
    func send(_ object: [String: Any]) {
      guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
        let line = String(data: data, encoding: .utf8) else { return }
      print(line); fflush(stdout)
    }
    func toolResult(_ value: [String: Any], error: Bool = false) -> [String: Any] {
      let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
      return ["content": [["type": "text", "text": String(data: data, encoding: .utf8)!]], "isError": error]
    }
    let properties: [String: Any] = [
      "newAlerts": ["type": "boolean", "description": "Notify on new replies"],
      "reminders": ["type": "boolean", "description": "Remind after five minutes unread"],
      "appearance": ["type": "string", "enum": appearances],
      "icloudSync": ["type": "boolean", "description": "Enable iCloud sync when available"],
      "networkMonitoring": ["type": "boolean", "description": "Show network transfer rates in the menu bar"],
      "cpuWarningPercent": ["type": "integer", "minimum": 1, "maximum": 100],
      "ramWarningPercent": ["type": "integer", "minimum": 1, "maximum": 100],
      "ssdWarningPercent": ["type": "integer", "minimum": 1, "maximum": 100],
      "contextWarningPercent": ["type": "integer", "minimum": 1, "maximum": 100]]
    while let line = readLine() {
      guard let data = line.data(using: .utf8),
        let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]); continue
      }
      guard let id = request["id"] else { continue }
      let method = request["method"] as? String ?? ""
      let params = request["params"] as? [String: Any] ?? [:]
      var result: [String: Any]
      switch method {
      case "initialize":
        let requested = params["protocolVersion"] as? String ?? ""
        let supported = ["2025-06-18", "2025-03-26", "2024-11-05"]
        result = ["protocolVersion": supported.contains(requested) ? requested : "2025-06-18",
                  "capabilities": ["tools": [:]], "serverInfo": ["name": "codemon", "version": "0.1.0"]]
      case "ping": result = [:]
      case "tools/list":
        result = ["tools": [
          ["name": "get_settings", "description": "Read Codemon's Mac settings and available appearances.",
           "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false]],
          ["name": "update_settings", "description": "Update Codemon's Mac notification preferences, appearance, iCloud sync, or resource and context warning thresholds.",
           "inputSchema": ["type": "object", "properties": properties, "additionalProperties": false]]]]
      case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        if name == "get_settings", args.isEmpty {
          result = toolResult(settings(defaults))
        } else if name == "update_settings" {
          if let error = update(args, defaults: defaults, syncAvailable: SyncStore.isLiveCloudKitAvailable) {
            result = toolResult(["error": error], error: true)
          } else {
            result = toolResult(settings(defaults))
          }
        } else { result = toolResult(["error": "Unknown tool or invalid arguments."], error: true) }
      default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]]); continue
      }
      send(["jsonrpc": "2.0", "id": id, "result": result])
    }
  }
}

extension Session {
  func notification(reminder: Bool) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    let agent = provider == .claude ? "Claude Code" : provider.rawValue
    content.title = agent + (reminder ? " · Unread for 5 min" : " · New reply")
    let name = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    content.body = name.isEmpty ? "Session " + key.prefix(8) : name
    content.sound = .default
    content.threadIdentifier = id
    return content
  }
}

@MainActor
final class Monitor: ObservableObject {
  @Published var machines = DashboardMachines()
  @Published var panelHeight: CGFloat = 650
  private(set) var cachedActivity = [String: Session]()
  @Published private var sample: SystemUsage?
  @Published var thresholds = WarningThresholds.load(from: .standard) {
    didSet {
      thresholds.save(to: defaults)
      changed?()
    }
  }
  @Published var networkMonitoring = UserDefaults.standard.bool(forKey: "networkMonitoring") {
    didSet {
      defaults.set(networkMonitoring, forKey: "networkMonitoring")
      changed?()
    }
  }
  var usage: SystemUsage? { sample?.applying(thresholds) }
  nonisolated private let scanner = Scanner(persistLimitHistory: true)
  nonisolated private let sampler = SystemSampler()
  @Published var agentLimits: [AgentLimit] = []
  @Published var snapshot = Snapshot()
  @Published var ledger = Ledger()
  @Published var denied = false
  @Published var showSessionCost = UserDefaults.standard.object(forKey: "showSessionCost") as? Bool ?? true {
    didSet {
      defaults.set(showSessionCost, forKey: "showSessionCost")
      refresh()
    }
  }
  @Published var updated: Date?
  @Published var syncStatus: SyncStatus = .off
  private var busy = false
  private var cloudBusy = false
  private var cloudNext = Date.distantPast
  private var cloud: [Session]?
  private var cloudStatus = "Connecting…"
  private var miniBusy = false
  private var lastMiniCheck = Date.distantPast
  private var local = Snapshot()
  private var remote: [Session]?
  private var miniStatus = "Connecting…"
  private let defaults = UserDefaults.standard
  private let center = UNUserNotificationCenter.current()
  private let inbox = InboxDelivery()
  private var contextAlarm = ContextAlarm()
  private var phoneAlertsAllowed: Bool?
  private let sync: SyncPublisher
  let recap = RecapController()
  let quickReply: MacQuickReply
  var changed: (() -> Void)?

  init() {
    defaults.register(defaults: [
      "newAlerts": true, "reminders": true, SyncPublisher.enabledKey: false,
    ])
    if let data = defaults.data(forKey: "ledger"),
      let saved = try? JSONDecoder().decode(Ledger.self, from: data)
    {
      ledger = saved
    }
    contextAlarm.alerted = Set(defaults.stringArray(forKey: "contextAlarmSessions") ?? [])
    sync = SyncPublisher(defaults: defaults)
    quickReply = MacQuickReply(deviceID: sync.deviceID, restore: sync.enabled && SyncStore.isLiveCloudKitAvailable)
    syncStatus = sync.status
    recap.changed = { [weak self] in
      self?.publishSyncReport(phoneAlertsAllowed: MacInputActivity.phoneAlertsAllowed())
      self?.changed?()
    }
    sync.onAccountChange = { [weak self] in
      self?.recap.resetSync()
      self?.quickReply.revoke()
    }
    sync.onRemoteReports = { [weak self] reports in
      self?.machines.update(reports)
    }
    sync.onStatusChange = { [weak self] status in
      self?.syncStatus = status
    }
    sync.onAcknowledge = { [weak self] ids in
      self?.applyRemoteAcknowledgments(ids)
    }
  }
  func setSyncEnabled(_ enabled: Bool) {
    if enabled { publishSyncReport(phoneAlertsAllowed: MacInputActivity.phoneAlertsAllowed()) }
    if !enabled, quickReply.enabled { quickReply.revoke() }
    sync.setEnabled(enabled)
    recap.syncFiles(enabled: enabled)
  }
  func refresh(manual: Bool = false) {
    recap.check()
    recap.syncFiles(enabled: sync.enabled)
    let allowsAlerts = MacInputActivity.phoneAlertsAllowed()
    if phoneAlertsAllowed != allowsAlerts {
      publishSyncReport(phoneAlertsAllowed: allowsAlerts)
    }
    if manual { sync.requestSync() }
    if !cloudBusy, Date() >= cloudNext {
      cloudBusy = true
      Task { @MainActor in
        defer {
          cloudBusy = false
          if updated != nil { combine() }
        }
        do {
          cloud = try await Cloud.scan()
          cloudNext = Date().addingTimeInterval(15)
        } catch {
          cloud = nil
          cloudStatus = ((error as? CloudError) ?? .offline).rawValue
          cloudNext = Date().addingTimeInterval(60)
        }
      }
    }
    if Mini.installed, !miniBusy, Date().timeIntervalSince(lastMiniCheck) >= 15 {
      miniBusy = true
      lastMiniCheck = Date()
      DispatchQueue.global(qos: .utility).async {
        let result = try? Mini.scan()
        DispatchQueue.main.async {
          self.miniBusy = false
          self.remote = result
          self.miniStatus = "Offline"
          if self.updated != nil { self.combine() }
        }
      }
    }
    guard !busy else { return }
    busy = true
    let estimateCosts = showSessionCost
    let allowReplies = sync.enabled && quickReply.enabled
    DispatchQueue.global(qos: .utility).async {
      let value = self.scanner.scan(estimateCosts: estimateCosts, quickReply: allowReplies)
      let usage = self.sampler.sample()
      let limits = self.scanner.codexLimits() + self.scanner.gravityLimits()
      DispatchQueue.main.async {
        self.busy = false
        self.sample = usage
        self.agentLimits = limits
        self.local = value
        self.updated = Date()
        self.combine()
      }
    }
  }
  private func combine() {
    var value = local
    if let remote {
      value.sessions += remote
      value.errors[.mini] = nil
    } else {
      value.errors[.mini] = miniStatus
    }
    if let cloud {
      value.sessions += cloud
      value.errors[.cloud] = nil
    } else {
      value.errors[.cloud] = cloudStatus
    }
    self.snapshot = value
    for session in contextAlarm.update(value.sessions, threshold: ContextAlarm.threshold(defaults)) {
      let content = UNMutableNotificationContent()
      content.title = "Codex · Context window nearly full"
      let name = session.title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
      content.body = "\(name.isEmpty ? "Session " + session.key.prefix(8) : name) · \(Int((session.contextFraction! * 100).rounded()))% used"
      content.sound = .default
      content.userInfo = [InboxNotification.providerKey: session.provider.rawValue,
                          InboxNotification.sessionKey: session.navigationKey ?? session.key]
      center.add(UNNotificationRequest(identifier: "context/" + session.id, content: content, trigger: nil))
    }
    defaults.set(Array(contextAlarm.alerted), forKey: "contextAlarmSessions")
    let previous = self.ledger.unread
    let alerts = self.ledger.update(value, at: Date())
    let pending = Set(ledger.unread.map(\.session))
    for row in value.sessions where pending.contains(row.id) { cachedActivity[row.id] = row }
    save(
      previous,
      alerts: alerts.filter {
        defaults.bool(forKey: $0.reminder ? "reminders" : "newAlerts")
      })
  }
  func permission() {
    center.getNotificationSettings { settings in
      DispatchQueue.main.async { self.denied = settings.authorizationStatus == .denied }
    }
  }
  func clear(_ session: String? = nil) {
    let previous = ledger.unread
    ledger.unread.removeAll { session == nil || $0.session == session }
    save(previous)
  }
  func applyRemoteAcknowledgments(_ ids: Set<String>) {
    guard !ids.isEmpty else { return }
    let previous = ledger.unread
    ledger.unread.removeAll { ids.contains($0.id) }
    guard previous.map(\.id) != ledger.unread.map(\.id) else { return }
    save(previous)
  }
  private func save(_ previous: [Reply], alerts: [Alert] = []) {
    let pending = Set(ledger.unread.map(\.session))
    cachedActivity = cachedActivity.filter { pending.contains($0.key) }
    inbox.update(
      InboxNotification(unread: ledger.unread, sessions: snapshot.sessions, alerts: alerts),
      unreadChanged: previous.map(\.id) != ledger.unread.map(\.id))
    if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: "ledger") }
    publishSyncReport(phoneAlertsAllowed: MacInputActivity.phoneAlertsAllowed())
    changed?()
  }

  private func publishSyncReport(phoneAlertsAllowed: Bool?) {
    self.phoneAlertsAllowed = phoneAlertsAllowed
    guard updated != nil else { return }
    sync.update(
      snapshot: snapshot,
      ledger: ledger,
      usage: sample,
      agentLimits: agentLimits,
      contextWarningThreshold: ContextAlarm.threshold(defaults),
      phoneAlertsAllowed: phoneAlertsAllowed,
      quickReplyOffers: sync.enabled ? quickReply.update(snapshot: snapshot, ledger: ledger) : nil,
      quickReplyFinishedIDs: quickReply.finishedIDs,
      recap: recap.syncedNotice
    )
  }
}

extension Provider {
  var tint: Color {
    switch self {
    case .cloud: return .cyan
    case .mini: return .blue
    case .codex: return .teal
    case .gravity: return .indigo
    case .claude: return .orange
    }
  }
  var symbol: String {
    switch self {
    case .cloud: return "cloud.fill"
    case .mini: return "macmini.fill"
    case .codex: return "terminal.fill"
    case .gravity: return "triangle.fill"
    case .claude: return "sun.max.fill"
    }
  }
}

final class DashboardNavigation: ObservableObject {
  @Published var preferences = false
  @Published var layout = HomeLayout.load(from: .standard) {
    didSet { layout.save(to: .standard) }
  }
}

private struct HomeLayoutEditor: View {
  @Binding var layout: HomeLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Picker("Dashboard height", selection: $layout.panelHeight) {
          Text("Auto").tag(Int?.none)
          ForEach(HomeLayout.panelHeights, id: \.self) { height in
            Text("\(height) pt").tag(Optional(height))
          }
        }
        .fixedSize()
        Spacer()
        Button("Reset layout") { layout = HomeLayout() }
          .disabled(layout == HomeLayout())
      }
      ForEach(layout.order, id: \.self) { section in
        HStack(spacing: 6) {
          Toggle(section.title, isOn: Binding(
            get: { !layout.hidden.contains(section) },
            set: { shown in
              if shown { layout.hidden.remove(section) } else { layout.hidden.insert(section) }
            }))
            .toggleStyle(.checkbox)
            .lineLimit(1)
            .accessibilityIdentifier("mac.home.\(section.rawValue)")
          Spacer(minLength: 0)
          Picker("\(section.title) height", selection: $layout.heights[section]) {
            Text("Auto").tag(Int?.none)
            ForEach(HomeLayout.heights, id: \.self) { height in
              Text("\(height) pt").tag(Optional(height))
            }
          }
          .labelsHidden()
          .frame(width: 77)
          .disabled(layout.hidden.contains(section))
          .help("Height of \(section.title)")
          moveButton(section, up: true)
          moveButton(section, up: false)
        }
      }
      Text("Auto fits the dashboard to the screen and its contents. Use Show all to expand shorter sections. Hiding a section keeps its alerts active.")
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func moveButton(_ section: HomeSection, up: Bool) -> some View {
    let label = "Move \(section.title) \(up ? "up" : "down")"
    return Button {
      layout.move(section, by: up ? -1 : 1)
    } label: {
      Image(systemName: up ? "chevron.up" : "chevron.down")
        .frame(width: 12)
    }
    .accessibilityLabel(label)
    .help(label)
    .disabled(section == (up ? layout.order.first : layout.order.last))
  }
}

struct Dashboard: View {
  @ObservedObject var monitor: Monitor
  @ObservedObject var navigation: DashboardNavigation
  var onHeightChange: ((CGFloat?) -> Void)? = nil
  var onAppearanceChange: ((AppearanceColorScheme) -> Void)? = nil
  @AppStorage("newAlerts") var newAlerts = true
  @AppStorage("reminders") var reminders = true
  @AppStorage("contextWarningPercent") var contextWarningPercent = ContextAlarm.standard
  @AppStorage(SyncPublisher.enabledKey) var icloudSync = false
  @AppStorage(AppearanceStorage.key) var appearanceID = AppearanceStorage.defaultID
  @AppStorage(AppearanceStorage.darkModeKey) private var darkMode = AppearanceColorScheme.system
  @AppStorage("settings.expanded.home") private var homeOpen = true
  @AppStorage("settings.expanded.resources") private var resourcesOpen = false
  @AppStorage("settings.expanded.context") private var contextOpen = false
  @AppStorage("settings.expanded.cost") private var costOpen = false
  @AppStorage("settings.expanded.appearance") private var appearanceOpen = false
  @AppStorage("settings.expanded.notifications") private var notificationsOpen = false
  @AppStorage("settings.expanded.sync") private var syncOpen = false
  #if canImport(Sparkle)
  @AppStorage("settings.expanded.updates") private var updatesOpen = false
  #endif
  @State private var expanded: String?
  #if canImport(Sparkle)
  @State private var automaticUpdateChecks = AppUpdater.shared.controller?.updater.automaticallyChecksForUpdates ?? false
  #endif

  private var style: AppearanceStyle {
    AppearanceCatalog.style(for: appearanceID)
  }

  private var effectiveColorScheme: AppearanceColorScheme {
    style.effectiveColorScheme(darkMode: darkMode)
  }

  private func syncDotColor(_ status: SyncStatus) -> Color {
    switch status {
    case .off, .unavailable: return style.isSystemDefault ? .secondary : style.text.tertiary.color
    case .syncing: return style.isSystemDefault ? .blue : style.accents.info.color
    case .synced: return style.isSystemDefault ? .green : style.accents.primary.color
    case .error: return style.isSystemDefault ? .orange : style.accents.warning.color
    }
  }

  @ViewBuilder
  private var styledDivider: some View {
    if style.isSystemDefault {
      Divider()
    } else {
      Rectangle()
        .fill(style.borders.divider.color)
        .frame(height: 1)
    }
  }

  private func sectionHeader(_ title: String) -> some View {
    Text(style.headingText(title))
      .font(
        .system(
          style.typography.headingUppercase ? .caption : .subheadline,
          design: style.typography.titleDesign.swiftUI,
          weight: style.typography.headingWeight.swiftUI
        )
      )
      .tracking(style.typography.headingTracking)
      .foregroundStyle(
        style.isSystemDefault
          ? Color.primary
          : (style.typography.headingUppercase ? style.text.secondary.color : style.text.primary.color)
      )
  }

  private var cardCornerRadius: CGFloat {
    CGFloat(style.radii.compactCard)
  }

  private func thresholdRow(_ label: String, _ value: Binding<Int>) -> some View {
    let limits = WarningThresholds.range
    return HStack(spacing: 10) {
      Text(label).font(.callout.weight(.medium)).frame(width: label == "Context" ? 58 : 36, alignment: .leading)
      Slider(
        value: Binding(
          get: { Double(value.wrappedValue) },
          set: {
            let percent = Int($0.rounded())
            if percent != value.wrappedValue { value.wrappedValue = percent }
          }),
        in: Double(limits.lowerBound)...Double(limits.upperBound)
      )
      .tint(style.isSystemDefault ? .teal : style.accents.primary.color)
      .accessibilityLabel("\(label) warning threshold")
      .accessibilityValue("\(value.wrappedValue)%")
      .accessibilityIdentifier("mac.threshold.\(label)")
      Text("\(value.wrappedValue)%")
        .monospacedDigit().frame(width: 42, alignment: .trailing)
      Stepper("\(label) warning threshold", value: value, in: limits)
        .labelsHidden()
        .accessibilityValue("\(value.wrappedValue)%")
    }
    .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
  }

  private func settingsSection<Content: View, Accessory: View>(
    _ title: String, isExpanded: Binding<Bool>, summary: String? = nil,
    @ViewBuilder accessory: () -> Accessory = { EmptyView() },
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Button {
          isExpanded.wrappedValue.toggle()
        } label: {
          HStack(spacing: 7) {
            Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
              .font(.caption.weight(.semibold))
              .frame(width: 12)
              .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
            sectionHeader(title)
            Spacer(minLength: 4)
            if let summary {
              Text(summary)
                .font(.caption.weight(.medium))
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                .lineLimit(1)
            }
          }
          .frame(minHeight: 22)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isExpanded.wrappedValue ? "Expanded" : "Collapsed")
        if isExpanded.wrappedValue { accessory() }
      }
      if isExpanded.wrappedValue { content() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var resourceWarnings: some View {
    settingsSection("Resource warnings", isExpanded: $resourcesOpen, accessory: {
      Button("Reset to \(WarningThresholds.standard)%") { monitor.thresholds = WarningThresholds() }
        .fixedSize()
        .disabled(monitor.thresholds == WarningThresholds())
    }) {
      thresholdRow("CPU", $monitor.thresholds.cpu)
      thresholdRow("RAM", $monitor.thresholds.ram)
      thresholdRow("SSD", $monitor.thresholds.ssd)
      Toggle("Network activity in menu bar", isOn: $monitor.networkMonitoring)
        .accessibilityIdentifier("mac.networkMonitoring")
      Text("Usage appears in the menu bar when it exceeds the limit. Set a limit to 100% to turn off that warning.")
        .font(.caption)
        .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var contentSpacing: CGFloat {
    switch style.elevation {
    case .crisp: return 9
    case .airy: return 13
    default: return 11
    }
  }

  private func openThread(_ session: Session) {
    guard let url = session.conversationURL,
      let bundleID = NotificationAgent.bundleIdentifier(for: session.provider.rawValue),
      let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    else { return }
    NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
  }

  private var machinePicker: some View {
    let report = monitor.machines.selected
    let name = report?.name ?? DeviceIdentity.computerName()
    return Menu {
      Button {
        monitor.machines.selectedID = nil
      } label: {
        if report == nil { Label("This Mac", systemImage: "checkmark") }
        else { Text("This Mac") }
      }
      ForEach(monitor.machines.reports) { machine in
        Button {
          monitor.machines.selectedID = machine.id
        } label: {
          if machine.id == report?.id { Label(machine.name, systemImage: "checkmark") }
          else { Text(machine.name) }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(name).lineLimit(1).truncationMode(.tail)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption2.weight(.semibold))
      }
      .font(.caption.weight(.medium))
      .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
    }
    .menuStyle(.borderlessButton)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: 140)
    .accessibilityLabel("Switch Mac, currently \(name)")
    .accessibilityIdentifier("mac.machinePicker")
  }

  private func remoteActivity(_ activities: [Activity], warnings: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionHeader(warnings ? "Large Context Window" : "Activity")
      if activities.isEmpty {
        Text("No activity to show").foregroundStyle(.secondary)
      }
      ForEach(activities) { activity in
        HStack {
          VStack(alignment: .leading, spacing: 3) {
            Text(activity.title).lineLimit(2).help(activity.title)
            Text(activity.agent).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if warnings, let percent = activity.contextWarningPercent {
            Text("\(percent)% context").foregroundStyle(.orange)
          }
          if activity.running {
            Image(systemName: "play.fill").accessibilityLabel("Running")
          }
          if !activity.replies.isEmpty {
            Label("\(activity.replies.count)", systemImage: "envelope.fill")
              .foregroundStyle(.orange)
              .accessibilityLabel("\(activity.replies.count) unread replies")
          }
        }
        .font(.callout)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(style.isSystemDefault ? Color.primary : style.text.primary.color)
  }

  private var localAgents: [AgentCount] {
    let active = monitor.snapshot.sessions.filter(\.running)
    let groups = Dictionary(grouping: monitor.ledger.unread, by: \.session)
    return Provider.allCases.filter { $0 != .mini || Mini.installed }.map { provider in
      let unavailable = provider == .cloud && monitor.snapshot.sessions.contains { $0.receiptsUnavailable }
      return AgentCount(
        name: provider.rawValue, running: active.filter { $0.provider == provider }.count,
        unread: unavailable ? nil : groups.keys.filter { $0.hasPrefix(provider.rawValue + "/") }.count,
        issue: monitor.snapshot.errors[provider])
    }
  }

  private func sessions(_ agents: [AgentCount]) -> some View {
    Grid(horizontalSpacing: 14, verticalSpacing: style.elevation == .crisp ? 8 : 10) {
      GridRow {
        Text(style.headingText("Agent")).gridColumnAlignment(.leading)
        Text(style.headingText("Running")).gridColumnAlignment(.trailing)
        Text(style.headingText("Unread")).gridColumnAlignment(.trailing)
      }
      .font(.caption.weight(style.typography.headingWeight.swiftUI))
      .tracking(style.typography.headingTracking)
      .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
      ForEach(agents) { agent in
        let provider = Provider(rawValue: agent.name)
        GridRow {
          HStack {
            Image(systemName: provider?.symbol ?? "terminal").foregroundStyle(provider?.tint ?? .secondary).frame(width: 19)
            Text(agent.name)
              .fontWeight(style.typography.rowTitleWeight.swiftUI)
              .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
            Spacer()
          }
          if let error = agent.issue {
            Text(error)
              .font(.caption)
              .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
              .gridCellColumns(2)
          } else {
            let count = agent.running
            Text("\(count)")
              .foregroundStyle(
                count > 0
                  ? (style.isSystemDefault ? Color.primary : style.text.primary.color)
                  : (style.isSystemDefault ? Color.secondary : style.text.tertiary.color)
              )
            if agent.unread == nil {
              Text("—")
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.tertiary.color)
                .help("Cloud read receipts unavailable")
            } else {
              let pending = agent.unread ?? 0
              Text("\(pending)")
                .foregroundStyle(
                  pending > 0
                    ? (style.isSystemDefault ? Color.orange : style.accents.warningInk.color)
                    : (style.isSystemDefault ? Color.secondary : style.text.tertiary.color)
                )
            }
          }
        }
        .font(.system(.body, design: style.typography.numericDesign.swiftUI, weight: .semibold))
        .monospacedDigit()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(style.elevation == .crisp ? 10 : 12)
    .background {
      if style.isSystemDefault {
        RoundedRectangle(cornerRadius: 12)
          .fill(.primary.opacity(0.05))
      } else {
        style.surfaces.card.color
          .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
      }
    }
    .overlay {
      if !style.isSystemDefault {
        RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
          .strokeBorder(style.borders.subtle.color, lineWidth: CGFloat(style.borders.width))
      }
    }
  }

  private func contextWarnings(_ highContext: [Session]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionHeader("Large Context Window")
      VStack(spacing: 5) {
        ForEach(highContext.sorted { ($0.contextFraction ?? 0) > ($1.contextFraction ?? 0) }) { session in
          HStack(spacing: 7) {
            Image(systemName: session.provider.symbol)
              .foregroundStyle(session.provider.tint).frame(width: 19)
            let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              ? "Untitled session" : session.title
            if session.conversationURL != nil {
              Button {
                openThread(session)
              } label: {
                HStack(spacing: 4) {
                  Text(title).lineLimit(1)
                  Image(systemName: "arrow.up.right.square")
                    .foregroundStyle(style.isSystemDefault ? Color.accentColor : style.accents.primaryInk.color)
                    .accessibilityHidden(true)
                  Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Open thread: \(title)")
              .help("Open thread in \(session.provider.rawValue)")
            } else {
              Text(title).lineLimit(1)
              Spacer(minLength: 4)
            }
            Text(session.contextFraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
              .monospacedDigit()
              .foregroundStyle(style.isSystemDefault ? Color.orange : style.accents.warningInk.color)
              .help("Reported context window usage")
          }
          .font(.caption)
          .frame(height: 18)
          .accessibilityElement(children: .contain)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func agentLimits(_ limits: [AgentLimit]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      sectionHeader("Agent limits")
      VStack(alignment: .leading, spacing: 6) {
        ForEach(limits) { limit in
          TimelineView(.periodic(from: .now, by: 60)) { context in
            // A scan can deliver a newer reading between minute ticks.
            let now = max(context.date, Date())
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 4) {
                Text("\(limit.provider) · \(limit.window)")
                  .font(.caption.weight(.medium))
                  .lineLimit(1)
                  .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if let reset = limit.reset, !(limit.remaining == 100 && reset <= now) {
                  Text(AgentLimit.resetDescription(reset, now: now))
                    .font(.caption)
                    .fixedSize()
                }
              }
              HStack(spacing: 4) {
                HStack(spacing: 3) {
                  Text("\(limit.remaining)% remaining")
                  if let observed = limit.observed {
                    Text("(as of \(AgentLimit.observationDescription(observed, now: now)))")
                      .foregroundStyle(.secondary)
                  }
                }
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if let forecast = limit.forecastStatus(at: now) {
                  Text(forecast)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(limit.upcomingExhaustion(at: now) != nil || limit.remaining == 0 ? Color.orange : Color.secondary)
                    .help("Blends the average since tracking began this window with medium and short-term usage. Longer trends carry more weight.")
                }
              }
            }
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var activity: some View {
    let unread = monitor.ledger.unread
    let active = monitor.snapshot.sessions.filter(\.running)
    let groups = Dictionary(grouping: unread, by: \.session)
    let ids = Set(groups.keys).union(active.map(\.id)).sorted {
      let lhs = groups[$0]?.last?.since ?? .distantPast
      let rhs = groups[$1]?.last?.since ?? .distantPast
      return lhs == rhs ? $0 < $1 : lhs > rhs
    }
    return VStack(spacing: contentSpacing) {
      HStack {
        sectionHeader("Activity")
        Spacer()
        if !unread.isEmpty {
          Button("Mark all read") { monitor.clear() }
            .buttonStyle(.link)
            .font(.callout.weight(.medium))
            .foregroundStyle(style.isSystemDefault ? Color.accentColor : style.accents.warningInk.color)
        }
      }
      if ids.isEmpty {
        Label(
          monitor.updated == nil ? "Checking sessions…" : "No activity to show",
          systemImage: "checkmark.circle"
        )
        .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
      } else {
        LazyVStack(spacing: 0) {
          ForEach(ids, id: \.self) { id in
            let live = monitor.snapshot.sessions.first { $0.id == id }
            let row = live ?? monitor.cachedActivity[id]
            let title = row?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let agent = String(id.prefix(while: { $0 != "/" }))
            let items = groups[id] ?? []
            let needsReply = live?.questionMarker.map { marker in
              items.contains { $0.marker == marker }
            } ?? false
            let open = expanded == id
            if id != ids.first { styledDivider }
            HStack(alignment: .top, spacing: 9) {
              Image(systemName: row?.provider.symbol ?? "clock")
                .foregroundStyle(
                  row?.provider.tint
                    ?? (style.isSystemDefault ? .secondary : style.text.tertiary.color)
                )
                .frame(width: 17, height: 18)
              VStack(alignment: .leading, spacing: 4) {
                Button {
                  expanded = open ? nil : id
                } label: {
                  HStack(spacing: 4) {
                    Text(
                      title.isEmpty
                        ? (live == nil ? "Waiting for \(agent)" : "Untitled session") : title
                    )
                    .fontWeight(style.typography.rowTitleWeight.swiftUI)
                    .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
                    .lineLimit(open ? nil : 1)
                    Spacer(minLength: 0)
                    if row?.preview != nil || live?.provider == .codex {
                      Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2)
                        .foregroundStyle(
                          style.isSystemDefault ? .secondary : style.text.tertiary.color)
                    }
                  }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if let message = row?.preview {
                  if open {
                    Text(verbatim: message)
                      .font(.callout)
                      .foregroundStyle(
                        style.isSystemDefault ? .primary : style.text.primary.color
                      )
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                  } else {
                    Button {
                      expanded = id
                    } label: {
                      Text(
                        verbatim: message.split(whereSeparator: { $0.isWhitespace }).joined(
                          separator: " ")
                      )
                      .font(.callout)
                      .foregroundStyle(
                        style.isSystemDefault ? .primary : style.text.secondary.color
                      )
                      .lineLimit(2).multilineTextAlignment(.leading)
                      .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Expand message")
                  }
                }
                HStack(spacing: 4) {
                  Text(agent)
                  if live == nil {
                    Text("· Offline")
                  } else if live?.running == true {
                    if style.isSystemDefault {
                      Text("· Running").foregroundStyle(.teal)
                    } else if style.typography.usePillIndicators {
                      Text("Running")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(style.accents.primaryInk.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(style.accents.primaryTint.color, in: Capsule())
                    } else {
                      Text("· Running").foregroundStyle(style.accents.primaryInk.color)
                    }
                  }
                  if let first = items.first {
                    if needsReply {
                      Label("Needs reply", systemImage: "questionmark.bubble.fill")
                        .fontWeight(.semibold)
                        .foregroundStyle(style.accents.infoInk.color)
                      Text("·")
                    } else {
                      Text("· Unread ·")
                        .foregroundStyle(
                          style.isSystemDefault ? .secondary : style.accents.warningInk.color)
                    }
                    Text(first.since, style: .relative)
                  }
                }
                .font(.caption)
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                if monitor.showSessionCost, let live, live.provider == .codex {
                  HStack {
                    if let estimate = live.estimatedSpendUSD {
                      Text("\(estimate.formatted(.currency(code: "USD"))) API est.\(live.spendIsPartial ? " (partial)" : "")")
                        .monospacedDigit()
                        .help("Standard API value of recorded tokens so far. Subscription charges may differ. Partial estimates omit unverified requests.")
                    } else if open {
                      Text("No priced usage yet")
                    }
                  }
                  .font(.caption)
                }
              }.frame(maxWidth: .infinity, alignment: .leading)
              Button {
                if let row { openThread(row) }
              } label: {
                Image(systemName: "arrow.up.right.square")
                  .font(.title3)
              }
              .buttonStyle(.plain)
              .disabled(row?.conversationURL == nil)
              .help(row?.conversationURL == nil ? "Direct thread link unavailable" : "Open thread in \(agent)")
              if !items.isEmpty {
                Button {
                  monitor.clear(id)
                } label: {
                  Image(systemName: "checkmark.circle")
                    .font(.title3)
                    .foregroundStyle(
                      style.isSystemDefault ? .primary : style.accents.warningInk.color)
                }
                .buttonStyle(.plain).help("Mark read in Codemon")
              }
            }.padding(.vertical, style.elevation == .crisp ? 7 : 9).padding(.trailing, 5)
          }
        }
      }
    }
  }

  private struct SizedCard<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var expanded = false
    @State private var contentHeight: CGFloat = 0

    var body: some View {
      let overflows = contentHeight > height
      VStack(alignment: .leading, spacing: 4) {
        content()
          .fixedSize(horizontal: false, vertical: true)
          .background {
            GeometryReader { proxy in
              Color.clear.onChange(of: proxy.size.height, initial: true) { _, value in
                contentHeight = value
              }
            }
          }
          .frame(height: expanded && overflows ? nil : height, alignment: .top)
          .clipped()
          .contentShape(Rectangle())
        if overflows {
          Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
            .buttonStyle(.link)
            .font(.caption)
        }
      }
    }
  }

  @ViewBuilder
  private func homeSection(_ section: HomeSection, warnings: [Session]) -> some View {
    let report = monitor.machines.selected
    switch section {
    case .usage:
      let readings = report.map { mac in
        mac.metrics.map { UsageReading($0.label, fraction: $0.fraction, detail: $0.detail) }
      } ?? monitor.usage?.readings ?? []
      if !readings.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          sectionHeader(report == nil ? "Resource warnings" : "System usage")
          UsagePanel(readings: readings)
        }
      }
    case .sessions:
      VStack(alignment: .leading, spacing: 6) {
        sectionHeader("Sessions")
        sessions(report?.agents ?? localAgents)
      }
    case .context:
      if let report { remoteActivity(report.contextWarnings, warnings: true) }
      else { contextWarnings(warnings) }
    case .limits: agentLimits(report.map { $0.agentLimits ?? [] } ?? monitor.agentLimits)
    case .activity:
      if let report { remoteActivity(report.activities) }
      else { activity }
    }
  }

  private var homeSections: some View {
    let report = monitor.machines.selected
    let warnings = ContextAlarm.exceedingSessions(monitor.snapshot.sessions, threshold: contextWarningPercent)
    let sections = navigation.layout.visible.filter { section in
      switch section {
      case .usage: return report.map { !$0.metrics.isEmpty } ?? (monitor.usage != nil)
      case .context: return !(report?.contextWarnings.isEmpty ?? warnings.isEmpty)
      case .limits: return report.map { !($0.agentLimits ?? []).isEmpty } ?? !monitor.agentLimits.isEmpty
      case .sessions, .activity: return true
      }
    }
    return VStack(spacing: contentSpacing) {
      if report == nil { RecapCard(controller: monitor.recap, style: style) }
      if sections.isEmpty {
        Text(navigation.layout.visible.isEmpty ? "All sections are hidden." : "No data for the selected sections.")
          .foregroundStyle(.secondary)
        Button("Edit home layout") {
          homeOpen = true
          navigation.preferences = true
        }
      }
      ForEach(sections, id: \.self) { section in
        if let height = navigation.layout.heights[section] {
          SizedCard(height: CGFloat(height)) { homeSection(section, warnings: warnings) }
        } else {
          homeSection(section, warnings: warnings)
        }
      }
    }
  }

  // The viewport excludes the fixed header and footer.
  // Measure the content inside it so Auto can shrink as well as grow.
  private func dashboardScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    let sections = content()
    return GeometryReader { viewport in
      let fixedHeight = monitor.panelHeight - viewport.size.height
      ScrollView {
        sections
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self) { proxy in
            ceil(proxy.size.height + fixedHeight)
          } action: { height in
            onHeightChange?(height)
          }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  var body: some View {
    let report = navigation.preferences ? nil : monitor.machines.selected
    VStack(spacing: contentSpacing) {
      HStack {
        Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
          .resizable()
          .interpolation(.high)
          .frame(width: 28, height: 28)
          .accessibilityHidden(true)
        Text("Codemon")
          .font(
            .system(
              .title3,
              design: style.typography.titleDesign.swiftUI,
              weight: style.typography.titleWeight.swiftUI
            )
          )
          .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          let notes = URL(string: "https://www.codemon.io/releases/#v\(version)")
        {
          Link(destination: notes) {
            Text("v\(version)").underline()
          }
            .font(.caption)
            .foregroundStyle(style.isSystemDefault ? Color.accentColor : style.accents.primaryInk.color)
            .help("Read the release notes for Codemon v\(version)")
            .accessibilityLabel("Codemon v\(version) release notes")
        }
        Spacer(minLength: 4)
        if !navigation.preferences && !monitor.machines.reports.isEmpty {
          machinePicker
        }
        Button {
          navigation.preferences.toggle()
        } label: {
          Image(systemName: navigation.preferences ? "xmark.circle.fill" : "gearshape")
            .foregroundStyle(
              navigation.preferences
                ? (style.isSystemDefault ? .primary : style.accents.primaryInk.color)
                : (style.isSystemDefault ? .primary : style.text.secondary.color)
            )
        }
        .help("Settings")
        .accessibilityLabel(navigation.preferences ? "Close Settings" : "Settings")
        .accessibilityIdentifier("mac.settingsButton")
      }.buttonStyle(.plain)
      if navigation.preferences {
        dashboardScroll {
          VStack(alignment: .leading, spacing: 11) {
            RecapMenu(controller: monitor.recap)
            styledDivider
            settingsSection("Home layout", isExpanded: $homeOpen) {
              HomeLayoutEditor(layout: $navigation.layout)
            }
            styledDivider
            resourceWarnings
            styledDivider
            settingsSection("Context window alarm", isExpanded: $contextOpen, summary: "\(contextWarningPercent)%") {
              thresholdRow("Context", $contextWarningPercent)
              Text("Alert when a local Codex agent reaches this percentage of its context window.")
                .font(.caption)
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                .fixedSize(horizontal: false, vertical: true)
            }
            styledDivider

            settingsSection("Session cost", isExpanded: $costOpen, summary: monitor.showSessionCost ? "On" : "Off") {
              Toggle("Show estimated session cost", isOn: $monitor.showSessionCost)
                .accessibilityIdentifier("mac.showSessionCost")
              Text("Show the estimated API value of local Codex usage in Activity. Subscription charges may differ.")
                .font(.caption)
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                .fixedSize(horizontal: false, vertical: true)
            }
            styledDivider

            settingsSection("Appearance", isExpanded: $appearanceOpen, summary: style.name) {
              if style.colorScheme == .system {
                AppearanceDarkModePicker(selection: $darkMode)
              }
              VStack(spacing: 5) {
                ForEach(AppearanceCatalog.all) { option in
                  AppearanceStyleOptionRow(
                    candidate: option,
                    activeStyle: style,
                    isSelected: option.id == style.id,
                    compact: true
                  ) {
                    appearanceID = option.id
                  }
                }
              }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mac.appearanceSection")

            styledDivider

            settingsSection("Notifications", isExpanded: $notificationsOpen) {
              Toggle("Notify on new replies", isOn: $newAlerts)
              Toggle("Remind me after 5 minutes unread", isOn: $reminders)
            }
            .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)

            styledDivider

            settingsSection("iCloud sync", isExpanded: $syncOpen, summary: monitor.syncStatus.label) {
              Toggle("Sync via iCloud", isOn: $icloudSync)
                .disabled(!SyncStore.isLiveCloudKitAvailable && !icloudSync)
                .onChange(of: icloudSync) { _, enabled in
                  monitor.setSyncEnabled(enabled)
                }
                .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
              Text("The iPhone companion requires iCloud sync. Sign in to iCloud with the same Apple Account on both devices.")
                .font(.callout)
                .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                .fixedSize(horizontal: false, vertical: true)
              HStack(spacing: 6) {
                Circle().fill(syncDotColor(monitor.syncStatus)).frame(width: 7, height: 7)
                switch monitor.syncStatus {
                case .synced(let date):
                  Text("iCloud: Synced ·")
                  Text(date, style: .time)
                case .off where !SyncStore.isLiveCloudKitAvailable:
                  Text("iCloud: Off (signed build required)")
                default:
                  Text("iCloud: \(monitor.syncStatus.label)")
                }
              }
              .font(.caption)
              .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
              Text(
                "Codex syncs read receipts. Clear Claude Code and Antigravity replies here. Clearing a reply only affects Codemon. iCloud sync shares session titles, counts, system metrics, agent limits, and context window warnings via your private iCloud account."
              )
              .font(.callout)
              .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
              .fixedSize(horizontal: false, vertical: true)
              if icloudSync && SyncStore.isLiveCloudKitAvailable {
                MacQuickReplySettings(replies: monitor.quickReply) { monitor.refresh(manual: true) }
              }
            }
            #if canImport(Sparkle)
            styledDivider
            settingsSection("Software updates", isExpanded: $updatesOpen) {
              Toggle("Automatically check for Codemon updates", isOn: Binding(
                get: { automaticUpdateChecks },
                set: { value in
                  automaticUpdateChecks = value
                  AppUpdater.shared.controller?.updater.automaticallyChecksForUpdates = value
                }))
                .disabled(AppUpdater.shared.controller == nil)
              if let controller = AppUpdater.shared.controller {
                HStack {
                  Group {
                    if let date = controller.updater.lastUpdateCheckDate {
                      Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                      Text("No software update checks yet.")
                    }
                  }
                  .font(.caption)
                  .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                  Spacer()
                  Button("Check Now") { controller.checkForUpdates(nil) }
                    .fixedSize()
                    .accessibilityLabel("Check for Codemon updates now")
                }
              } else {
                Text("Software updates are unavailable in this build.")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
            #endif
          }
          .toggleStyle(.switch)
          .controlSize(.small)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.trailing, 2)
        }
        .frame(maxHeight: .infinity)
      } else {
        if report != nil, case .error(let message) = monitor.syncStatus {
          Label(message, systemImage: "exclamationmark.icloud").font(.caption).foregroundStyle(.orange)
        }
        dashboardScroll {
          homeSections
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 12)
        }
        .id(report?.id)
        // Keep the indicator in the popover margin, clear of values and buttons.
        .padding(.trailing, -12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }
      if monitor.denied {
        Button("Allow Codemon alerts in System Settings") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        }
        .buttonStyle(.link)
        .foregroundStyle(style.isSystemDefault ? .accentColor : style.accents.warningInk.color)
      }
      styledDivider
      HStack {
        Button {
          monitor.refresh(manual: true)
        } label: {
          Label("Refresh dashboard", systemImage: "arrow.clockwise")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .help(report == nil ? "Refresh sessions and system usage" : "Refresh iCloud reports")
        .accessibilityIdentifier("mac.refreshButton")
        if let report {
          if report.stale {
            Text("Stale").foregroundStyle(.orange)
          }
          Text("Updated \(report.updated, style: .relative) ago")
            .help(report.updated.formatted())
        } else if let date = monitor.updated {
          Text("Last updated \(date, style: .time)")
        } else {
          Text("Refreshing dashboard…")
        }
        Spacer()
        Button("Quit Codemon") { NSApp.terminate(nil) }
          .buttonStyle(.plain)
          .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
      }
      .font(.caption)
      .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
    }
    .padding(16)
    .frame(width: 392, height: monitor.panelHeight, alignment: .top)
    .background {
      if !style.isSystemDefault {
        AppearanceCanvasBackground(style: style)
      }
    }
    .environment(\.appearanceStyle, style)
    .tint(style.isSystemDefault ? .teal : style.accents.primary.color)
    .preferredColorScheme(effectiveColorScheme.preferredColorScheme)
    .onChange(of: navigation.layout.panelHeight) { onHeightChange?(nil) }
    .onChange(of: effectiveColorScheme, initial: true) { _, scheme in
      onAppearanceChange?(scheme)
    }
  }
}

extension NSAttributedString {
  func canReplaceMenuTitle(_ current: NSAttributedString, popoverShown: Bool) -> Bool {
    // AppKit follows the variable-width status button as it resizes.
    !popoverShown || size().width == current.size().width
  }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSPopoverDelegate {
  private var item: NSStatusItem?
  let popover = NSPopover()
  private var dashboardWindow: NSWindow?
  private var pendingReopen: Task<Void, Never>?
  private var lastNotificationClick: ContinuousClock.Instant?
  let monitor = Monitor()
  let navigation = DashboardNavigation()
  private func applyPopoverAppearance(_ scheme: AppearanceColorScheme) {
    switch scheme {
    case .system:
      popover.appearance = nil
    case .light:
      popover.appearance = NSAppearance(named: .aqua)
    case .dark:
      popover.appearance = NSAppearance(named: .darkAqua)
    }
    dashboardWindow?.appearance = popover.appearance
  }

  private func applySavedPopoverAppearance() {
    let defaults = UserDefaults.standard
    let style = AppearanceCatalog.style(for: defaults.string(forKey: AppearanceStorage.key))
    let darkMode = defaults.string(forKey: AppearanceStorage.darkModeKey)
      .flatMap(AppearanceColorScheme.init(rawValue:)) ?? .system
    applyPopoverAppearance(style.effectiveColorScheme(darkMode: darkMode))
  }

  #if CLOUDKIT_BUILD
  func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
    guard let change = CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification,
      change.recordID?.recordName.hasPrefix(QuickReplyEngine.recordPrefix) == true else { return }
    monitor.quickReply.receivedChange()
  }
  #endif

  private func installStatusItem() {
    // A stale status item can still report itself as visible after a reopen.
    // Replace it before restoring badges so the icon gets a slot first.
    if let item { NSStatusBar.system.removeStatusItem(item) }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.isVisible = true
    item.button?.target = self
    item.button?.action = #selector(toggle)
    item.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Codemon")
    item.button?.imagePosition = .imageLeading
    self.item = item
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if canImport(Sparkle)
    _ = AppUpdater.shared
    #endif
    DistributedNotificationCenter.default().addObserver(
      forName: SettingsMCP.changed, object: nil, queue: .main
    ) { [weak self] notification in
      guard let changes = notification.userInfo else { return }
      MainActor.assumeIsolated {
      for key in ["newAlerts", "reminders", AppearanceStorage.key, ContextAlarm.key] {
        if let value = changes[key] { UserDefaults.standard.set(value, forKey: key) }
      }
      if let values = changes["resourceWarningPercent"] as? [String: Int] {
        let current = self?.monitor.thresholds ?? WarningThresholds()
        self?.monitor.thresholds = WarningThresholds(
          cpu: values["cpu"] ?? current.cpu, ram: values["ram"] ?? current.ram,
          ssd: values["ssd"] ?? current.ssd)
      }
      if let enabled = changes["networkMonitoring"] as? Bool {
        self?.monitor.networkMonitoring = enabled
      }
      if let enabled = changes[SyncPublisher.enabledKey] as? Bool {
        UserDefaults.standard.set(enabled, forKey: SyncPublisher.enabledKey)
        self?.monitor.setSyncEnabled(enabled)
      }
      }
    }
    installStatusItem()
    popover.animates = false
    popover.behavior = .transient
    popover.delegate = self
    applySavedPopoverAppearance()
    let host = NSHostingController(
      rootView: Dashboard(monitor: monitor, navigation: navigation, onHeightChange: { [weak self] height in
        self?.scheduleDashboardResize(contentHeight: height)
      }) { [weak self] scheme in
        self?.applyPopoverAppearance(scheme)
      })
    host.sizingOptions = []
    popover.contentViewController = host
    monitor.changed = { [weak self] in
      guard let self else { return }
      let running = monitor.snapshot.sessions.filter(\.running).count
      let unread = Set(monitor.ledger.unread.map(\.session)).count
      let title = NSMutableAttributedString(
        string: " \(running)  \(unread > 0 ? "●":"○") \(unread)")
      if monitor.recap.unread { title.append(NSAttributedString(string: "  ★ Recap")) }
      let contextCount = ContextAlarm.exceedingCount(
        monitor.snapshot.sessions, threshold: ContextAlarm.threshold(.standard))
      let menuFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      if contextCount > 0 {
      title.append(NSAttributedString(string: "  "))
      if let symbol = NSImage(systemSymbolName: "brain", accessibilityDescription: "Large context windows")?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
          symbol.draw(in: rect)
          NSColor.systemOrange.setFill()
          rect.fill(using: .sourceAtop)
          return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(
          x: 0, y: (menuFont.ascender + menuFont.descender - size.height) / 2,
          width: size.width, height: size.height)
        title.append(NSAttributedString(attachment: attachment))
      }
      title.append(NSAttributedString(string: " \(contextCount)", attributes: [.foregroundColor: NSColor.systemOrange]))
      }
      let suffix = monitor.usage?.attributedWarnings ?? NSAttributedString(string: "")
      func stacked(_ top: String, _ bottom: String, color: NSColor) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let width = ceil(max((top as NSString).size(withAttributes: attributes).width,
                             (bottom as NSString).size(withAttributes: attributes).width)) + 3
        let size = NSSize(width: width, height: 22)
        let image = NSImage(size: size, flipped: false) { _ in
          (top as NSString).draw(at: NSPoint(x: 0, y: 11), withAttributes: attributes)
          (bottom as NSString).draw(at: NSPoint(x: 0, y: 1), withAttributes: attributes)
          return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: (menuFont.ascender + menuFont.descender - size.height) / 2,
                                   width: size.width, height: size.height)
        return NSAttributedString(attachment: attachment)
      }
      if monitor.networkMonitoring {
        let rates = monitor.usage?.network
        title.append(NSAttributedString(string: "  "))
        title.append(stacked("↑ " + (rates.map { NetworkRates.format($0.upload) } ?? "—"),
                             "↓ " + (rates.map { NetworkRates.format($0.download) } ?? "—"), color: .labelColor))
      }
      for reading in monitor.usage?.readings ?? [] {
        guard let color = reading.warningColor else { continue }
        title.append(NSAttributedString(string: "  "))
        title.append(stacked(reading.label, reading.percent, color: color))
      }
      title.addAttribute(
        .font, value: menuFont,
        range: NSRange(location: 0, length: title.length))
      if let button = item?.button, title.canReplaceMenuTitle(button.attributedTitle, popoverShown: popover.isShown) {
        button.attributedTitle = title
      }
      item?.button?.toolTip = "Codemon · \(running) running · \(unread) unread"
        + " · \(contextCount) sessions at or above context limit" + suffix.string
        + (monitor.networkMonitoring ? " · Network ↑ \(monitor.usage?.network.map { NetworkRates.format($0.upload) } ?? "—") ↓ \(monitor.usage?.network.map { NetworkRates.format($0.download) } ?? "—")" : "")
    }
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.requestAuthorization(options: [.alert, .sound]) { _, _ in
      Task { @MainActor in self.monitor.permission() }
    }
    monitor.refresh()
    let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.monitor.refresh() }
    }
    timer.tolerance = 0.5
    RunLoop.main.add(timer, forMode: .common)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    // Notification responses and reopen events can arrive in either order.
    if let click = lastNotificationClick, click.duration(to: .now) < .milliseconds(500) {
      return false
    }
    pendingReopen?.cancel()
    pendingReopen = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
      self?.showDashboardWindow(restoreStatusItem: true)
    }
    return false
  }

  private func showDashboardWindow(restoreStatusItem: Bool = false) {
    if popover.isShown { popover.close() }
    if restoreStatusItem { installStatusItem() }
    if dashboardWindow == nil {
      let window = NSWindow(contentRect: NSRect(origin: .zero, size: popover.contentSize),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.title = "Codemon"
      window.isReleasedWhenClosed = false
      window.collectionBehavior = [.moveToActiveSpace]
      dashboardWindow = window
    }
    guard let window = dashboardWindow else { return }
    // Move the existing dashboard so Settings and session state stay in sync.
    if let host = popover.contentViewController {
      popover.contentViewController = nil
      window.contentViewController = host
    }
    prepareDashboard()
    if !window.isVisible { window.center() }
    window.makeKeyAndOrderFront(nil)
  }

  @objc func toggle() {
    if popover.isShown { popover.performClose(nil) } else { show() }
  }
  func popoverDidClose(_ notification: Notification) {
    // Rebuild from the latest readings, including changes made in Settings.
    monitor.changed?()
  }
  private var measuredHeight: CGFloat = 650

  private var resizeScheduled = false

  // AppKit can enter a nested run loop if we resize the popover during SwiftUI layout.
  // Apply only the latest measurement after the current layout pass finishes.
  private func scheduleDashboardResize(contentHeight: CGFloat?) {
    if let contentHeight { measuredHeight = contentHeight }
    guard !resizeScheduled else { return }
    resizeScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.resizeScheduled = false
      self.resizeDashboard()
    }
  }

  private func resizeDashboard() {
    let window = dashboardWindow.flatMap { $0.contentViewController == nil ? nil : $0 }
    let screen = window?.screen ?? item?.button?.window?.screen ?? NSScreen.main
    let height = navigation.layout.resolvedHeight(content: measuredHeight, screen: screen?.visibleFrame.height ?? 700)
    if monitor.panelHeight != height { monitor.panelHeight = height }
    let size = NSSize(width: 392, height: height)
    if let window {
      if window.contentView?.frame.size != size { window.setContentSize(size) }
    } else if popover.contentSize != size {
      popover.contentSize = size
    }
  }

  private func prepareDashboard() {
    monitor.permission()
    monitor.refresh()
    applySavedPopoverAppearance()
    NSApp.activate(ignoringOtherApps: true)
    resizeDashboard()
  }

  func show() {
    guard let button = item?.button else { return }
    if let host = dashboardWindow?.contentViewController {
      dashboardWindow?.orderOut(nil)
      dashboardWindow?.contentViewController = nil
      popover.contentViewController = host
    }
    navigation.preferences = false
    prepareDashboard()
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler(
      notification.request.content.interruptionLevel == .passive
        ? [.list] : [.banner, .sound, .list])
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    let provider = info[InboxNotification.providerKey] as? String
    let sessionKey = info[InboxNotification.sessionKey] as? String
    Task { @MainActor in
      self.pendingReopen?.cancel()
      self.lastNotificationClick = .now
      if self.popover.isShown { self.popover.performClose(nil) }
      if response.notification.request.identifier == RecapController.notificationID,
        let key = info["month"] as? String {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier { self.monitor.recap.open(key) }
        completionHandler()
        return
      }
      guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
        let provider, let bundleID = NotificationAgent.bundleIdentifier(for: provider),
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
      else {
        self.showDashboardWindow()
        completionHandler()
        return
      }
      let configuration = NSWorkspace.OpenConfiguration()
      let urls = NotificationAgent.conversationURL(provider: provider, key: sessionKey).map { [$0] } ?? []
      NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) {
        _, error in
        Task { @MainActor in
          if error != nil { self.showDashboardWindow() }
          completionHandler()
        }
      }
    }
  }
}

if CommandLine.arguments.contains("--mcp") {
  SettingsMCP.run()
} else if CommandLine.arguments.contains("--test-notification-icon") {
  Task {
    let code = await NotificationIconDiagnostic.run()
    exit(code)
  }
  dispatchMain()
} else if CommandLine.arguments.contains("--notification-count") {
  UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
    print(
      "Delivered:", notifications.count, "shared:",
      notifications.filter { $0.request.identifier == InboxNotification.identifier }.count)
    exit(0)
  }
  dispatchMain()
} else if let idx = CommandLine.arguments.firstIndex(of: "--export-dashboard") {
  guard idx + 1 < CommandLine.arguments.count else {
    fputs("Usage: Codemon --export-dashboard PATH\n", stderr)
    exit(2)
  }
  let path = CommandLine.arguments[idx + 1]
  do {
    let state = try DashboardExporter.exportCurrentLocal(to: path)
    let count = state.devices.values.first?.activities.count ?? 0
    print("Exported dashboard snapshot (\(count) activities) to \(path)")
    exit(0)
  } catch {
    fputs("Export failed: \(error.localizedDescription)\n", stderr)
    exit(1)
  }
} else if CommandLine.arguments.contains("--diagnose") {
  let done = DispatchSemaphore(value: 0)
  Task.detached {
    defer { done.signal() }
    do {
      let rows = try await Cloud.scan()
      print(
        "Codex · Cloud", rows.count, "tracked,", rows.filter(\.running).count, "running,",
        rows.contains(where: { $0.receiptsUnavailable })
          ? "unread unavailable" : "\(rows.flatMap(\.markers).count) unread")
    } catch { print("Codex · Cloud", ((error as? CloudError) ?? .offline).rawValue) }
  }
  let sampler = SystemSampler()
  var snapshot = Scanner().scan()
  if Mini.installed {
    do {
      snapshot.sessions += try Mini.scan()
      snapshot.errors[.mini] = nil
    } catch { snapshot.errors[.mini] = "Remote read failed: " + String(describing: error) }
  }
  Thread.sleep(forTimeInterval: 1)
  let usage = sampler.sample().applying(.load(from: .standard))
  for reading in usage.readings {
    print(reading.label, reading.percent, reading.detail)
  }
  print("Menu metrics:", usage.menuSuffix)
  done.wait()
  for p in Provider.allCases where p != .cloud {
    let rows = snapshot.sessions.filter { $0.provider == p }
    print(p.rawValue, rows.filter { $0.preview != nil }.count, "previews")
    print(
      p.rawValue,
      snapshot.errors[p]
        ?? "\(rows.count) tracked, \(rows.filter(\.running).count) running, \(p.nativeReceipts ? String(rows.flatMap(\.markers).count) : "local") unread"
    )
  }
} else {
  MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Delegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
