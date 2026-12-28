import Foundation
import IOKit
import SystemConfiguration

#if CLOUDKIT_BUILD
  import CloudKit
#endif

enum DeviceIdentity {
  static let defaultsKey = "syncDeviceID"

  static func id(in defaults: UserDefaults = .standard, persist: Bool = true) -> String {
    if let existing = defaults.string(forKey: defaultsKey), !existing.isEmpty {
      return existing
    }
    if persist {
      let created = UUID().uuidString
      defaults.set(created, forKey: defaultsKey)
      return created
    }
    return hardwareUUID() ?? UUID().uuidString
  }

  static func hardwareUUID() -> String? {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    let property = IORegistryEntryCreateCFProperty(
      service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
    let value = property?.takeRetainedValue() as? String
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    return trimmed
  }

  static func computerName() -> String {
    if let name = SCDynamicStoreCopyComputerName(nil, nil) as String? {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    let host = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
    return host.isEmpty ? "Mac" : host
  }
}

enum MacInputActivity {
  static func phoneAlertsAllowed() -> Bool? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }

    guard let value = IORegistryEntryCreateCFProperty(
      service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0
    )?.takeRetainedValue() as? NSNumber else { return nil }
    let idleSeconds = value.doubleValue / 1_000_000_000
    guard idleSeconds.isFinite, idleSeconds >= 0 else { return nil }
    return idleSeconds >= MacReport.phoneNotificationIdleInterval
  }
}

enum ReportMapper {
  static let maxTitleLength = 160
  static let maxIssueLength = 80

  static func sanitizeTitle(_ raw: String, fallbackKey: String) -> String {
    let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard !collapsed.isEmpty else {
      let shortKey = String(fallbackKey.prefix(8))
      return shortKey.isEmpty ? "Session" : "Session " + shortKey
    }
    guard collapsed.count > maxTitleLength else { return collapsed }
    return String(collapsed.prefix(maxTitleLength - 1)) + "…"
  }

  static func sanitizeIssue(_ raw: String) -> String {
    let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard collapsed.count > maxIssueLength else { return collapsed }
    return String(collapsed.prefix(maxIssueLength - 1)) + "…"
  }

  static func makeReport(
    deviceID: String,
    deviceName: String,
    snapshot: Snapshot,
    ledger: Ledger,
    usage: SystemUsage?,
    agentLimits: [AgentLimit] = [],
    contextWarningThreshold: Int = ContextAlarm.standard,
    phoneAlertsAllowed: Bool? = nil,
    includeMini: Bool = Mini.installed,
    now: Date = Date()
  ) -> MacReport {
    let metrics = (usage?.readings ?? []).map { reading in
      Metric(label: reading.label, fraction: reading.fraction, detail: reading.detail)
    }

    let active = snapshot.sessions.filter(\.running)
    let warningIDs = Set(
      ContextAlarm.exceedingSessions(active, threshold: contextWarningThreshold).map(\.id))
    let unread = ledger.unread
    let receiptsUnavailable = snapshot.sessions.contains(where: { $0.receiptsUnavailable })

    let agents = Provider.allCases
      .filter { $0 != .mini || includeMini }
      .map { provider -> AgentCount in
        if let error = snapshot.errors[provider] {
          return AgentCount(
            name: provider.rawValue, running: 0, unread: nil, issue: sanitizeIssue(error))
        }
        let running = active.filter { $0.provider == provider }.count
        let pending = unread.filter { $0.session.hasPrefix(provider.rawValue + "/") }.count
        let unreadCount: Int? = (provider == .cloud && receiptsUnavailable) ? nil : pending
        return AgentCount(name: provider.rawValue, running: running, unread: unreadCount, issue: nil)
      }

    let groups = Dictionary(grouping: unread, by: \.session)
    let sessionsByID = Dictionary(
      snapshot.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let activityIDs = Array(Set(groups.keys).union(active.map(\.id))).sorted { lhs, rhs in
      let lhsDate = groups[lhs]?.last?.since ?? .distantPast
      let rhsDate = groups[rhs]?.last?.since ?? .distantPast
      if lhsDate != rhsDate { return lhsDate > rhsDate }
      let lhsRunning = sessionsByID[lhs]?.running ?? false
      let rhsRunning = sessionsByID[rhs]?.running ?? false
      if lhsRunning != rhsRunning { return lhsRunning && !rhsRunning }
      return lhs < rhs
    }

    let activities = activityIDs.map { sessionID -> Activity in
      let row = sessionsByID[sessionID]
      let agent = row?.provider.rawValue ?? String(sessionID.prefix(while: { $0 != "/" }))
      let fallbackKey =
        row?.key ?? String(sessionID.drop(while: { $0 != "/" }).dropFirst())
      let title = sanitizeTitle(row?.title ?? "", fallbackKey: fallbackKey)
      let running = row?.running ?? false
      var replies = [String: Date]()
      for item in groups[sessionID] ?? [] {
        replies[item.id] = item.since
      }
      let questionReplyID = row?.questionMarker.map { "\(sessionID)/\($0)" }
      return Activity(
        id: sessionID,
        agent: agent,
        title: title,
        running: running,
        replies: replies,
        contextWarningPercent: warningIDs.contains(sessionID)
          ? row?.contextFraction.map { Int(($0 * 100).rounded()) }
          : nil,
        questionReplyID: questionReplyID.flatMap { replies[$0] == nil ? nil : $0 }
      )
    }

    return MacReport(
      id: deviceID,
      name: deviceName,
      updated: now,
      metrics: metrics,
      agents: agents,
      activities: activities,
      agentLimits: agentLimits,
      phoneAlertsAllowed: phoneAlertsAllowed
    )
  }

  static func makeSyncState(
    deviceID: String,
    deviceName: String,
    snapshot: Snapshot,
    ledger: Ledger,
    usage: SystemUsage?,
    agentLimits: [AgentLimit] = [],
    contextWarningThreshold: Int = ContextAlarm.standard,
    phoneAlertsAllowed: Bool? = nil,
    includeMini: Bool = Mini.installed,
    now: Date = Date()
  ) -> SyncState {
    let report = makeReport(
      deviceID: deviceID,
      deviceName: deviceName,
      snapshot: snapshot,
      ledger: ledger,
      usage: usage,
      agentLimits: agentLimits,
      contextWarningThreshold: contextWarningThreshold,
      phoneAlertsAllowed: phoneAlertsAllowed,
      includeMini: includeMini,
      now: now
    )
    return SyncState(devices: [report.id: report])
  }
}

enum DashboardExporter {
  static func export(
    to path: String,
    snapshot: Snapshot,
    baseLedger: Ledger,
    usage: SystemUsage?,
    deviceID: String,
    deviceName: String,
    agentLimits: [AgentLimit] = [],
    contextWarningThreshold: Int = ContextAlarm.standard,
    phoneAlertsAllowed: Bool? = nil,
    includeMini: Bool = Mini.installed,
    now: Date = Date()
  ) throws -> SyncState {
    var workingLedger = baseLedger
    _ = workingLedger.update(snapshot, at: now)
    let state = ReportMapper.makeSyncState(
      deviceID: deviceID,
      deviceName: deviceName,
      snapshot: snapshot,
      ledger: workingLedger,
      usage: usage,
      agentLimits: agentLimits,
      contextWarningThreshold: contextWarningThreshold,
      phoneAlertsAllowed: phoneAlertsAllowed,
      includeMini: includeMini,
      now: now
    )
    let url = URL(fileURLWithPath: path)
    let directory = url.deletingLastPathComponent()
    if !FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let data = try SyncCoding.encode(state, prettyPrinted: true)
    try data.write(to: url, options: .atomic)
    return state
  }

  static func exportCurrentLocal(to path: String, defaults: UserDefaults = .standard) throws
    -> SyncState
  {
    let baseLedger: Ledger
    if let data = defaults.data(forKey: "ledger"),
      let saved = try? JSONDecoder().decode(Ledger.self, from: data)
    {
      baseLedger = saved
    } else {
      baseLedger = Ledger()
    }

    let cloudBox = CloudResultBox()
    let cloudDone = DispatchSemaphore(value: 0)
    Task.detached {
      defer { cloudDone.signal() }
      do {
        cloudBox.set(sessions: try await Cloud.scan(), error: nil)
      } catch {
        cloudBox.set(sessions: nil, error: ((error as? CloudError) ?? .offline).rawValue)
      }
    }

    let sampler = SystemSampler()
    let scanner = Scanner()
    var snapshot = scanner.scan()
    let includeMini = Mini.installed
    if includeMini {
      do {
        snapshot.sessions += try Mini.scan()
        snapshot.errors[.mini] = nil
      } catch {
        snapshot.errors[.mini] = "Offline"
      }
    }

    // Allow a brief interval so CPU delta is populated.
    Thread.sleep(forTimeInterval: 0.6)
    let usage = sampler.sample()

    if cloudDone.wait(timeout: .now() + 5) == .success {
      let result = cloudBox.get()
      if let sessions = result.sessions {
        snapshot.sessions += sessions
        snapshot.errors[.cloud] = nil
      } else {
        snapshot.errors[.cloud] = result.error ?? CloudError.offline.rawValue
      }
    } else {
      snapshot.errors[.cloud] = CloudError.offline.rawValue
    }

    let deviceID = DeviceIdentity.id(in: defaults, persist: false)
    let deviceName = DeviceIdentity.computerName()
    return try export(
      to: path,
      snapshot: snapshot,
      baseLedger: baseLedger,
      usage: usage,
      deviceID: deviceID,
      deviceName: deviceName,
      agentLimits: scanner.codexLimits() + scanner.gravityLimits(),
      contextWarningThreshold: ContextAlarm.threshold(defaults),
      phoneAlertsAllowed: MacInputActivity.phoneAlertsAllowed(),
      includeMini: includeMini
    )
  }
}

private final class CloudResultBox: @unchecked Sendable {
  private let lock = NSLock()
  private var sessions: [Session]?
  private var error: String?

  func set(sessions: [Session]?, error: String?) {
    lock.lock()
    self.sessions = sessions
    self.error = error
    lock.unlock()
  }

  func get() -> (sessions: [Session]?, error: String?) {
    lock.lock()
    defer { lock.unlock() }
    return (sessions, error)
  }
}

enum SyncStatus: Equatable {
  case off
  case unavailable
  case syncing
  case synced(Date)
  case error(String)

  var label: String {
    switch self {
    case .off: return "Off"
    case .unavailable: return "Requires signed iCloud build"
    case .syncing: return "Syncing…"
    case .synced: return "Synced"
    case .error(let message): return message
    }
  }
}

struct PublishDigest: Equatable {
  let agents: [AgentCount]
  let activities: [Activity]
  let agentLimits: [AgentLimit]?
  let phoneAlertsAllowed: Bool?
  let recap: RecapNotice?
  let quickReplyEnabled: Bool?
  let quickReplyOpenSessions: Bool?
  let quickReplyFinishedIDs: [String]?

  init(report: MacReport) {
    self.agents = report.agents
    self.activities = report.activities
    self.agentLimits = report.agentLimits
    self.phoneAlertsAllowed = report.phoneAlertsAllowed
    self.recap = report.recap
    self.quickReplyEnabled = report.quickReplyEnabled
    self.quickReplyOpenSessions = report.quickReplyOpenSessions
    self.quickReplyFinishedIDs = report.quickReplyFinishedIDs
  }
}

struct DashboardMachines {
  private(set) var reports: [MacReport] = []
  var selectedID: String?

  var selected: MacReport? {
    reports.first { $0.id == selectedID }
  }

  mutating func update(_ reports: [MacReport]) {
    self.reports = reports
    if selected == nil { selectedID = nil }
  }
}

@MainActor
final class SyncPublisher {
  nonisolated static let enabledKey = "icloudSync"
  nonisolated static let defaultHeartbeatInterval: TimeInterval = 60

  let deviceID: String
  let deviceName: String
  private let isAvailable: Bool
  private let heartbeatInterval: TimeInterval
  private let backoffBase: TimeInterval
  private let publishHandler: @Sendable (MacReport) async throws -> SyncPublishResult
  private let clock: () -> Date

  private(set) var enabled: Bool
  private(set) var status: SyncStatus {
    didSet {
      if oldValue != status { onStatusChange?(status) }
    }
  }

  var onStatusChange: ((SyncStatus) -> Void)?
  var onRemoteReports: (([MacReport]) -> Void)?
  var onAccountChange: (() -> Void)?
  var onAcknowledge: ((Set<String>) -> Void)?

  private var latestReport: MacReport?
  private var latestDigest: PublishDigest?
  private var lastPublishedDigest: PublishDigest?
  private var lastPublishedAt: Date = .distantPast
  private var nextRetryAt: Date = .distantPast
  private var consecutiveFailures = 0
  private var forceNext = false
  private var inFlight: Task<Void, Never>?
  private var retryTask: Task<Void, Never>?
  private var accountObserver: NSObjectProtocol?

  init(
    defaults: UserDefaults = .standard,
    deviceName: String = DeviceIdentity.computerName(),
    isAvailable: Bool = SyncStore.isLiveCloudKitAvailable,
    heartbeatInterval: TimeInterval = SyncPublisher.defaultHeartbeatInterval,
    backoffBase: TimeInterval = 5,
    clock: @escaping () -> Date = Date.init,
    publishHandler: @escaping @Sendable (MacReport) async throws -> SyncPublishResult = {
      try await SyncStore.publish($0)
    }
  ) {
    self.deviceID = DeviceIdentity.id(in: defaults, persist: true)
    self.deviceName = deviceName
    self.isAvailable = isAvailable
    self.heartbeatInterval = heartbeatInterval
    self.backoffBase = backoffBase
    self.clock = clock
    self.publishHandler = publishHandler
    let initialEnabled = defaults.bool(forKey: Self.enabledKey)
    self.enabled = initialEnabled
    if !initialEnabled {
      self.status = .off
    } else if !isAvailable {
      self.status = .unavailable
    } else {
      self.status = .syncing
    }

    #if CLOUDKIT_BUILD
      if isAvailable {
        self.accountObserver = NotificationCenter.default.addObserver(
          forName: .CKAccountChanged, object: nil, queue: .main
        ) { [weak self] _ in
          Task { @MainActor in
            self?.handleAccountChange()
          }
        }
      }
    #endif
  }

  deinit {
    inFlight?.cancel()
    retryTask?.cancel()
    if let accountObserver {
      NotificationCenter.default.removeObserver(accountObserver)
    }
  }

  func setEnabled(_ newValue: Bool) {
    guard enabled != newValue else { return }
    enabled = newValue
    if !enabled {
      inFlight?.cancel()
      inFlight = nil
      retryTask?.cancel()
      retryTask = nil
      resetSyncState()
      status = .off
      return
    }
    resetSyncState()
    guard isAvailable else {
      status = .unavailable
      return
    }
    status = .syncing
    forceNext = true
    evaluateAndSchedule()
  }

  func handleAccountChange() {
    onAccountChange?()
    inFlight?.cancel()
    inFlight = nil
    retryTask?.cancel()
    retryTask = nil
    resetSyncState()
    guard enabled else {
      status = .off
      return
    }
    guard isAvailable else {
      status = .unavailable
      return
    }
    status = .syncing
    forceNext = true
    evaluateAndSchedule()
  }

  func update(
    snapshot: Snapshot,
    ledger: Ledger,
    usage: SystemUsage?,
    agentLimits: [AgentLimit] = [],
    contextWarningThreshold: Int = ContextAlarm.standard,
    phoneAlertsAllowed: Bool? = nil,
    includeMini: Bool = Mini.installed,
    quickReplyOffers: [QuickReplyOffer]? = nil,
    quickReplyFinishedIDs: [String] = [],
    recap: RecapNotice? = nil
  ) {
    var report = ReportMapper.makeReport(
      deviceID: deviceID,
      deviceName: deviceName,
      snapshot: snapshot,
      ledger: ledger,
      usage: usage,
      agentLimits: agentLimits,
      contextWarningThreshold: contextWarningThreshold,
      phoneAlertsAllowed: phoneAlertsAllowed,
      includeMini: includeMini,
      now: clock()
    )
    report.recap = recap
    report.applyQuickReplyOffers(quickReplyOffers)
    if quickReplyOffers != nil, UserDefaults.standard.bool(forKey: "quickReply.openSessions") {
      report.quickReplyOpenSessions = true
    }
    if quickReplyOffers != nil && !quickReplyFinishedIDs.isEmpty {
      report.quickReplyFinishedIDs = quickReplyFinishedIDs
    }
    latestReport = report
    latestDigest = PublishDigest(report: report)
    evaluateAndSchedule()
  }

  func requestSync() {
    guard enabled else { return }
    guard isAvailable else {
      status = .unavailable
      return
    }
    forceNext = true
    nextRetryAt = .distantPast
    retryTask?.cancel()
    retryTask = nil
    evaluateAndSchedule()
  }

  func waitForIdle() async {
    while let task = inFlight {
      await task.value
    }
  }

  static func backoffDelay(failures: Int, base: TimeInterval = 5, maxDelay: TimeInterval = 300)
    -> TimeInterval
  {
    let exponent = Double(max(0, min(failures - 1, 6)))
    return min(maxDelay, base * pow(2.0, exponent))
  }

  private func resetSyncState() {
    onRemoteReports?([])
    lastPublishedDigest = nil
    lastPublishedAt = .distantPast
    nextRetryAt = .distantPast
    consecutiveFailures = 0
    forceNext = false
  }

  private func evaluateAndSchedule() {
    guard enabled else {
      status = .off
      return
    }
    guard isAvailable else {
      status = .unavailable
      return
    }
    guard let report = latestReport, let digest = latestDigest else { return }
    let now = clock()
    let changed = digest != lastPublishedDigest
    let heartbeatDue = now.timeIntervalSince(lastPublishedAt) >= heartbeatInterval
    guard forceNext || changed || heartbeatDue else { return }

    if consecutiveFailures > 0 && !forceNext && now < nextRetryAt {
      return
    }
    guard inFlight == nil else { return }

    let reportToSend = report
    let digestToSend = digest
    forceNext = false
    retryTask?.cancel()
    retryTask = nil
    if lastPublishedAt == .distantPast || consecutiveFailures > 0 {
      status = .syncing
    }

    inFlight = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let result = try await self.publishHandler(reportToSend)
        guard !Task.isCancelled, self.enabled else { return }
        self.consecutiveFailures = 0
        self.nextRetryAt = .distantPast
        self.lastPublishedAt = self.clock()
        if let merged = result.state.devices[self.deviceID] {
          let mergedDigest = PublishDigest(report: merged)
          self.lastPublishedDigest = mergedDigest
          if self.latestDigest == digestToSend {
            self.latestReport = merged
            self.latestDigest = mergedDigest
          }
        } else {
          self.lastPublishedDigest = digestToSend
        }
        let others = result.state.devices.values.filter { $0.id != self.deviceID }.sorted {
          let order = $0.name.localizedStandardCompare($1.name)
          return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        self.onRemoteReports?(others)
        self.status = .synced(self.lastPublishedAt)
        self.inFlight = nil

        if !result.acknowledged.isEmpty {
          self.onAcknowledge?(result.acknowledged)
        }
        self.evaluateAndSchedule()
      } catch {
        guard !Task.isCancelled, self.enabled else { return }
        self.inFlight = nil
        self.handleFailure(error)
      }
    }
  }

  private func handleFailure(_ error: Error) {
    if let syncError = error as? SyncError,
      [.noAccount, .restricted, .notConfigured].contains(syncError)
    {
      onRemoteReports?([])
    }
    if let syncError = error as? SyncError, syncError == .notConfigured {
      status = .unavailable
      return
    }
    consecutiveFailures += 1
    let delay = Self.backoffDelay(failures: consecutiveFailures, base: backoffBase)
    nextRetryAt = clock().addingTimeInterval(delay)
    if let syncError = error as? SyncError {
      switch syncError {
      case .offline:
        status = .error("Offline · Retrying")
      case .noAccount:
        status = .error("Sign in to iCloud")
      default:
        status = .error(syncError.localizedDescription)
      }
    } else {
      status = .error("Offline · Retrying")
    }
    scheduleRetry(after: delay)
  }

  private func scheduleRetry(after delay: TimeInterval) {
    retryTask?.cancel()
    let nanos = UInt64(max(0.01, delay) * 1_000_000_000)
    retryTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: nanos)
      guard !Task.isCancelled, let self, self.enabled else { return }
      self.evaluateAndSchedule()
    }
  }
}
