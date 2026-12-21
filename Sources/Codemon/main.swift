import AppKit
import SwiftUI
import UserNotifications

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
  @Published var panelHeight: CGFloat = 650
  private(set) var cachedActivity = [String: Session]()
  @Published private var sample: SystemUsage?
  @Published var thresholds = WarningThresholds.load(from: .standard) {
    didSet {
      thresholds.save(to: defaults)
      changed?()
    }
  }
  var usage: SystemUsage? { sample?.applying(thresholds) }
  nonisolated private let scanner = Scanner()
  nonisolated private let sampler = SystemSampler()
  @Published var snapshot = Snapshot()
  @Published var ledger = Ledger()
  @Published var denied = false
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
  private let sync: SyncPublisher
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
    sync = SyncPublisher(defaults: defaults)
    syncStatus = sync.status
    sync.onStatusChange = { [weak self] status in
      self?.syncStatus = status
    }
    sync.onAcknowledge = { [weak self] ids in
      self?.applyRemoteAcknowledgments(ids)
    }
  }
  func setSyncEnabled(_ enabled: Bool) {
    sync.setEnabled(enabled)
  }
  func refresh(manual: Bool = false) {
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
    DispatchQueue.global(qos: .utility).async {
      let value = self.scanner.scan()
      let usage = self.sampler.sample()
      DispatchQueue.main.async {
        self.busy = false
        self.sample = usage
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
    if updated != nil {
      sync.update(snapshot: snapshot, ledger: ledger, usage: sample)
    }
    changed?()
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

struct Dashboard: View {
  @ObservedObject var monitor: Monitor
  var onAppearanceChange: ((AppearanceStyle) -> Void)? = nil
  @AppStorage("newAlerts") var newAlerts = true
  @AppStorage("reminders") var reminders = true
  @AppStorage(SyncPublisher.enabledKey) var icloudSync = false
  @AppStorage(AppearanceStorage.key) var appearanceID = AppearanceStorage.defaultID
  @State var preferences = false
  @State private var expanded: String?

  private var style: AppearanceStyle {
    AppearanceCatalog.style(for: appearanceID)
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
      Text(label).font(.callout.weight(.medium)).frame(width: 36, alignment: .leading)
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

  private var resourceWarnings: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        sectionHeader("Resource warnings")
        Spacer()
        Button("Reset to \(WarningThresholds.standard)%") { monitor.thresholds = WarningThresholds() }
          .disabled(monitor.thresholds == WarningThresholds())
      }
      thresholdRow("CPU", $monitor.thresholds.cpu)
      thresholdRow("RAM", $monitor.thresholds.ram)
      thresholdRow("SSD", $monitor.thresholds.ssd)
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

  var body: some View {
    let unread = monitor.ledger.unread
    let active = monitor.snapshot.sessions.filter(\.running)
    let groups = Dictionary(grouping: unread, by: \.session)
    let ids = Array(Set(groups.keys).union(active.map(\.id))).sorted {
      let lhs = groups[$0]?.last?.since ?? .distantPast
      let rhs = groups[$1]?.last?.since ?? .distantPast
      return lhs == rhs ? $0 < $1 : lhs > rhs
    }
    VStack(spacing: contentSpacing) {
      HStack {
        Image(systemName: "waveform.path.ecg")
          .font(.title2.weight(style.typography.titleWeight.swiftUI))
          .foregroundStyle(style.isSystemDefault ? .teal : style.accents.primary.color)
        Text("Codemon")
          .font(
            .system(
              .title3,
              design: style.typography.titleDesign.swiftUI,
              weight: style.typography.titleWeight.swiftUI
            )
          )
          .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
        Spacer()
        Button {
          monitor.refresh(manual: true)
        } label: {
          Image(systemName: "arrow.clockwise")
            .foregroundStyle(style.isSystemDefault ? .primary : style.text.secondary.color)
        }
        .help("Refresh")
        .accessibilityIdentifier("mac.refreshButton")
        Button {
          preferences.toggle()
        } label: {
          Image(systemName: preferences ? "xmark.circle.fill" : "gearshape")
            .foregroundStyle(
              preferences
                ? (style.isSystemDefault ? .primary : style.accents.primaryInk.color)
                : (style.isSystemDefault ? .primary : style.text.secondary.color)
            )
        }
        .help("Settings")
        .accessibilityLabel(preferences ? "Close Settings" : "Settings")
        .accessibilityIdentifier("mac.settingsButton")
      }.buttonStyle(.plain)
      if preferences {
        ScrollView {
          VStack(alignment: .leading, spacing: 11) {
            resourceWarnings
            styledDivider

            VStack(alignment: .leading, spacing: 7) {
              HStack {
                sectionHeader("Appearance")
                Spacer()
                Text(style.name)
                  .font(.caption.weight(.medium))
                  .foregroundStyle(style.isSystemDefault ? .secondary : style.accents.primaryInk.color)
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

            VStack(alignment: .leading, spacing: 10) {
              Toggle("Notify on new replies", isOn: $newAlerts)
              Toggle("Remind me after 5 minutes unread", isOn: $reminders)
            }
            .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)

            styledDivider

            VStack(alignment: .leading, spacing: 8) {
              Toggle("Sync via iCloud", isOn: $icloudSync)
                .disabled(!SyncStore.isLiveCloudKitAvailable && !icloudSync)
                .onChange(of: icloudSync) { _, enabled in
                  monitor.setSyncEnabled(enabled)
                }
                .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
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
                "Codex syncs read receipts. Clear Claude Code and Antigravity replies here. Clearing a reply only affects Codemon. iCloud sync shares only session titles, counts, and system metrics via your private iCloud account."
              )
              .font(.callout)
              .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
              .fixedSize(horizontal: false, vertical: true)
            }
          }
          .toggleStyle(.switch)
          .controlSize(.small)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.trailing, 2)
        }
        .frame(maxHeight: .infinity)
      } else {
        if let usage = monitor.usage { UsagePanel(usage: usage) }
        Grid(horizontalSpacing: 14, verticalSpacing: style.elevation == .crisp ? 9 : 11) {
          GridRow {
            Text(style.headingText("Sessions")).gridColumnAlignment(.leading)
            Text(style.headingText("Running")).gridColumnAlignment(.trailing)
            Text(style.headingText("Unread")).gridColumnAlignment(.trailing)
          }
          .font(.caption.weight(style.typography.headingWeight.swiftUI))
          .tracking(style.typography.headingTracking)
          .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
          ForEach(Provider.allCases.filter { $0 != .mini || Mini.installed }, id: \.self) { p in
            GridRow {
              HStack {
                Image(systemName: p.symbol).foregroundStyle(p.tint).frame(width: 19)
                Text(p.rawValue)
                  .fontWeight(style.typography.rowTitleWeight.swiftUI)
                  .foregroundStyle(style.isSystemDefault ? .primary : style.text.primary.color)
                Spacer()
              }
              if let error = monitor.snapshot.errors[p] {
                Text(error)
                  .font(.caption)
                  .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                  .gridCellColumns(2)
              } else {
                let count = active.filter { $0.provider == p }.count
                let pending = unread.filter { $0.session.hasPrefix(p.rawValue + "/") }.count
                Text("\(count)")
                  .foregroundStyle(
                    count > 0
                      ? (style.isSystemDefault ? Color.primary : style.text.primary.color)
                      : (style.isSystemDefault ? Color.secondary : style.text.tertiary.color)
                  )
                if p == .cloud
                  && monitor.snapshot.sessions.contains(where: { $0.receiptsUnavailable })
                {
                  Text("—")
                    .foregroundStyle(style.isSystemDefault ? .secondary : style.text.tertiary.color)
                    .help("Cloud read receipts unavailable")
                } else {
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
        .padding(style.elevation == .crisp ? 11 : 13)
        .background {
          if style.isSystemDefault {
            RoundedRectangle(cornerRadius: 12)
              .fill(.primary.opacity(0.05))
          } else {
            ZStack(alignment: .topLeading) {
              style.surfaces.card.color
              if style.elevation == .layered, let glow = style.surfaces.ambientGlow {
                LinearGradient(
                  colors: [glow.color.opacity(0.08), Color.clear],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              }
            }
            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
          }
        }
        .overlay {
          if !style.isSystemDefault {
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
              .strokeBorder(style.borders.subtle.color, lineWidth: CGFloat(style.borders.width))
          }
        }
        .shadow(
          color: style.elevation == .airy ? Color.black.opacity(0.06) : .clear,
          radius: style.elevation == .airy ? 8 : 0,
          x: 0,
          y: style.elevation == .airy ? 3 : 0
        )
        HStack {
          sectionHeader("Activity")
          Spacer()
          if !unread.isEmpty {
            if style.isSystemDefault {
              Button("Mark all read") { monitor.clear() }.buttonStyle(.link).font(.callout)
            } else {
              Button {
                monitor.clear()
              } label: {
                Text("Mark all read")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(style.accents.warningInk.color)
                  .padding(.horizontal, 9)
                  .padding(.vertical, 4)
                  .background(
                    style.accents.warningTint.color,
                    in: RoundedRectangle(
                      cornerRadius: style.badgeCornerRadius(height: 22),
                      style: .continuous
                    )
                  )
                  .overlay(
                    RoundedRectangle(
                      cornerRadius: style.badgeCornerRadius(height: 22),
                      style: .continuous
                    )
                    .strokeBorder(style.accents.warning.color.opacity(0.32), lineWidth: 0.75)
                  )
              }
              .buttonStyle(.plain)
            }
          }
        }
        if ids.isEmpty {
          Label(
            monitor.updated == nil ? "Checking sessions…" : "No activity to show",
            systemImage: "checkmark.circle"
          )
          .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
          .frame(maxHeight: .infinity)
        } else {
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(ids, id: \.self) { id in
                let live = monitor.snapshot.sessions.first { $0.id == id }
                let row = live ?? monitor.cachedActivity[id]
                let title = row?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let agent = String(id.prefix(while: { $0 != "/" }))
                let items = groups[id] ?? []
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
                        if row?.preview != nil {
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
                        Text("· \(items.count) unread ·")
                          .foregroundStyle(
                            style.isSystemDefault ? .secondary : style.accents.warningInk.color)
                        Text(first.since, style: .relative)
                      }
                    }
                    .font(.caption)
                    .foregroundStyle(style.isSystemDefault ? .secondary : style.text.secondary.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                  }.frame(maxWidth: .infinity, alignment: .leading)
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
          }.frame(maxHeight: .infinity)
        }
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
        if let date = monitor.updated {
          Text("Checked")
          Text(date, style: .time)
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
    .preferredColorScheme(style.preferredColorScheme)
    .onAppear {
      onAppearanceChange?(style)
    }
    .onChange(of: appearanceID) { _, newValue in
      onAppearanceChange?(AppearanceCatalog.style(for: newValue))
    }
  }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let popover = NSPopover()
  let monitor = Monitor()
  private func applyPopoverAppearance(_ style: AppearanceStyle) {
    switch style.colorScheme {
    case .system:
      popover.appearance = nil
    case .light:
      popover.appearance = NSAppearance(named: .aqua)
    case .dark:
      popover.appearance = NSAppearance(named: .darkAqua)
    }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    item.button?.target = self
    item.button?.action = #selector(toggle)
    item.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Codemon")
    item.button?.imagePosition = .imageLeading
    popover.behavior = .transient
    applyPopoverAppearance(
      AppearanceCatalog.style(for: UserDefaults.standard.string(forKey: AppearanceStorage.key)))
    let host = NSHostingController(
      rootView: Dashboard(monitor: monitor) { [weak self] style in
        self?.applyPopoverAppearance(style)
      })
    host.sizingOptions = []
    popover.contentViewController = host
    monitor.changed = { [weak self] in
      guard let self else { return }
      let running = monitor.snapshot.sessions.filter(\.running).count
      let unread = monitor.ledger.unread.count
      let title = NSMutableAttributedString(
        string: " \(running)  \(unread > 0 ? "●":"○") \(unread)")
      let suffix = monitor.usage?.attributedWarnings ?? NSAttributedString(string: "")
      title.append(suffix)
      title.addAttribute(
        .font, value: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
        range: NSRange(location: 0, length: title.length))
      item.button?.attributedTitle = title
      item.button?.toolTip = "Codemon · \(running) running · \(unread) unread" + suffix.string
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
    show()
    return false
  }
  @objc func toggle() {
    if popover.isShown { popover.performClose(nil) } else { show() }
  }
  func show() {
    guard let button = item.button else { return }
    monitor.permission()
    monitor.refresh()
    applyPopoverAppearance(
      AppearanceCatalog.style(for: UserDefaults.standard.string(forKey: AppearanceStorage.key)))
    NSApp.activate(ignoringOtherApps: true)
    // Keep the top anchored as the activity list grows or replies expand.
    let screen = button.window?.screen ?? NSScreen.main
    monitor.panelHeight = min(650, (screen?.visibleFrame.height ?? 700) - 40)
    popover.contentSize = NSSize(width: 392, height: monitor.panelHeight)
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
    Task { @MainActor in
      self.show()
      completionHandler()
    }
  }
}

if CommandLine.arguments.contains("--test-notification-icon") {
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
    app.run()
  }
}
