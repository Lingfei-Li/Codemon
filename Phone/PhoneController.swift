import CloudKit
import Foundation
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

enum CloudAccountState: Equatable {
  case fixture
  case checking
  case available
  case noAccount
  case restricted
  case temporarilyUnavailable
  case couldNotDetermine

  var displayName: String {
    switch self {
    case .fixture: return "Fixture Mode"
    case .checking: return "Checking…"
    case .available: return "Signed In"
    case .noAccount: return "Not Signed In"
    case .restricted: return "Restricted"
    case .temporarilyUnavailable: return "Temporarily Unavailable"
    case .couldNotDetermine: return "Unavailable"
    }
  }
}

enum SyncIssue: Equatable {
  case offline
  case cloudKit(String)
  case fixture(String)

  var title: String {
    switch self {
    case .offline: return "Offline"
    case .cloudKit: return "iCloud Sync Issue"
    case .fixture: return "Fixture Error"
    }
  }

  var message: String {
    switch self {
    case .offline:
      return "Unable to reach iCloud. Check your connection and pull to refresh."
    case .cloudKit(let detail):
      return detail
    case .fixture(let detail):
      return detail
    }
  }

  var compactBannerText: String {
    switch self {
    case .offline:
      return "Offline — showing last synced snapshot"
    case .cloudKit(let detail):
      return detail
    case .fixture(let detail):
      return detail
    }
  }

  var systemImage: String {
    switch self {
    case .offline: return "wifi.slash"
    case .cloudKit: return "exclamationmark.icloud"
    case .fixture: return "doc.badge.gearshape"
    }
  }
}

enum PhoneRefreshReason {
  case initial
  case foreground
  case periodic
  case manual
  case remoteNotification
  case accountChanged
}

@MainActor
final class PhoneController: ObservableObject {
  static let shared = PhoneController()
  static let cloudKitContainerID = SyncStore.containerIdentifier

  private enum DefaultsKey {
    static let cachedState = "codemon.phone.cachedSyncState"
    static let selectedDeviceID = "codemon.phone.selectedDeviceID"
    static let lastFetchedAt = "codemon.phone.lastFetchedAt"
    static let accountRecordName = "codemon.phone.accountRecordName"
    static let newAlertsEnabled = "codemon.phone.newAlertsEnabled"
    static let remindersEnabled = "codemon.phone.remindersEnabled"
    static let quickReplies = "codemon.phone.quickReplies"
    static let liveActivityEnabled = "codemon.phone.liveActivityEnabled"
  }

  private struct PendingRead {
    let token: UUID
    let deviceID: String
    let ids: Set<String>
  }

  private struct TrackedReply: Codable, Equatable {
    let deviceID: String
    let created: Date
    var ready = false
  }

  @Published private var trackedReplies: [String: TrackedReply] = [:] {
    didSet {
      if trackedReplies.isEmpty {
        defaults.removeObject(forKey: DefaultsKey.quickReplies)
      } else if let data = try? JSONEncoder().encode(trackedReplies) {
        defaults.set(data, forKey: DefaultsKey.quickReplies)
      }
    }
  }

  @Published private(set) var state = SyncState()
  @Published var selectedDeviceID: String? {
    didSet {
      guard !isFixtureMode, selectedDeviceID != oldValue else { return }
      if let selectedDeviceID {
        defaults.set(selectedDeviceID, forKey: DefaultsKey.selectedDeviceID)
      } else {
        defaults.removeObject(forKey: DefaultsKey.selectedDeviceID)
      }
    }
  }
  @Published private(set) var isLoading = true
  @Published private(set) var isRefreshing = false
  @Published private(set) var lastFetchedAt: Date?
  @Published private(set) var accountStatus: CloudAccountState
  @Published private(set) var syncIssue: SyncIssue?
  @Published private(set) var writeError: String?
  @Published private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
  @Published var openRecap: RecapSelection?
  @Published private(set) var openedRecaps: Set<String> = []

  @Published private(set) var recapAlertsEnabled: Bool
  @Published private(set) var newReplyAlertsEnabled: Bool
  @Published private(set) var remindersEnabled: Bool
  @Published private(set) var contextAlertsEnabled: Bool
  @Published private(set) var liveActivityEnabled: Bool
  @Published private(set) var subscriptionActive = false
  @Published private(set) var hasVerifiedAccountThisLaunch: Bool

  let reviewGate: ReviewGate
  @Published private(set) var lastSuccessfulFetch: Date?
  let isFixtureMode: Bool

  private let defaults: UserDefaults
  private let notificationManager: PhoneNotificationManager
  private let liveActivityManager = PhoneLiveActivityManager()
  private var syncedState = SyncState()
  private var pendingReads: [PendingRead] = []
  private var registeredForRemoteNotifications = false
  private var activeRefreshTask: Task<Void, Never>?
  private var needsFollowUpRefresh = false
  private var markReadChain: Task<Void, Never>?
  private var accountObserver: NSObjectProtocol?

  init(
    defaults: UserDefaults = .standard,
    notificationManager: PhoneNotificationManager? = nil
  ) {
    let fixture = PhoneLaunchMode.isFixture
    self.reviewGate = ReviewGate(defaults: defaults)
    self.isFixtureMode = fixture
    self.defaults = defaults
    if !fixture { openedRecaps = Set(defaults.stringArray(forKey: "recap.openedIDs") ?? []) }
    self.notificationManager = notificationManager ?? PhoneNotificationManager(defaults: defaults)
    self.accountStatus = fixture ? .fixture : .checking
    self.hasVerifiedAccountThisLaunch = fixture
    let recapAlerts = !fixture && (defaults.object(forKey: PhoneNotificationManager.recapKey) as? Bool ?? defaults.bool(forKey: DefaultsKey.newAlertsEnabled))
    self.recapAlertsEnabled = recapAlerts
    if !fixture { defaults.set(recapAlerts, forKey: PhoneNotificationManager.recapKey) }
    self.newReplyAlertsEnabled = fixture ? false : defaults.bool(forKey: DefaultsKey.newAlertsEnabled)
    self.remindersEnabled = fixture ? false : defaults.bool(forKey: DefaultsKey.remindersEnabled)
    self.contextAlertsEnabled =
      !fixture && defaults.bool(forKey: PhoneNotificationManager.contextAlertsKey)
    self.liveActivityEnabled = defaults.object(forKey: DefaultsKey.liveActivityEnabled) as? Bool ?? true

    if !fixture {
      if let data = defaults.data(forKey: DefaultsKey.quickReplies),
        let saved = try? JSONDecoder().decode([String: TrackedReply].self, from: data) {
        trackedReplies = saved
      }
      loadCachedState()
      accountObserver = NotificationCenter.default.addObserver(
        forName: .CKAccountChanged,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          await self?.handleAccountChanged()
        }
      }
    }
  }

  deinit {
    if let accountObserver {
      NotificationCenter.default.removeObserver(accountObserver)
    }
  }

  var sortedDevices: [MacReport] {
    state.devices.values.sorted { lhs, rhs in
      let order = lhs.name.localizedStandardCompare(rhs.name)
      if order != .orderedSame {
        return order == .orderedAscending
      }
      return lhs.id < rhs.id
    }
  }

  var selectedReport: MacReport? {
    guard hasVerifiedAccountThisLaunch else { return nil }
    if let selectedDeviceID, let report = state.devices[selectedDeviceID] {
      return report
    }
    return state.devices.values.max { lhs, rhs in
      if lhs.updated != rhs.updated {
        return lhs.updated < rhs.updated
      }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
    }
  }

  func selectDevice(_ id: String) {
    guard state.devices[id] != nil else { return }
    selectedDeviceID = id
    updateLiveActivity()
  }

  // Keep only opaque request IDs and delivery state on disk. The encrypted
  // mailbox is fetched only when the user opens Chat.
  func trackQuickReply(_ request: QuickReplyRequest, deviceID: String) {
    guard !isFixtureMode, state.devices[deviceID] != nil else { return }
    trackedReplies[request.id] = TrackedReply(deviceID: deviceID, created: request.created)
  }

  var readyQuickReplyMac: MacReport? {
    guard !trackedReplies.isEmpty else { return nil }
    return sortedDevices.first { report in
      report.quickReplyEnabled == true &&
        trackedReplies.values.contains { $0.ready && $0.deviceID == report.id }
    }
  }

  func clearQuickReplies(deviceID: String, seen: Set<String>? = nil) {
    let remaining = trackedReplies.filter { id, reply in
      reply.deviceID != deviceID || seen?.contains(id) == false
    }
    guard remaining.count != trackedReplies.count else { return }
    trackedReplies = remaining
    if !remaining.values.contains(where: { $0.ready }) {
      notificationManager.clearQuickReplyAlert()
    }
  }

  private func checkQuickReplies() async {
    guard !trackedReplies.isEmpty else { return }
    var next = trackedReplies.filter { Date().timeIntervalSince($0.value.created) < 86400 }
    var finishedDevice: String?
    for (id, reply) in next {
      guard let report = state.devices[reply.deviceID], report.quickReplyEnabled == true else {
        next.removeValue(forKey: id)
        continue
      }
      if !reply.ready, report.quickReplyFinishedIDs?.contains(id) == true {
        next[id]?.ready = true
        if !report.stale { finishedDevice = report.id }
      }
    }
    if next != trackedReplies { trackedReplies = next }
    if let finishedDevice, newReplyAlertsEnabled, UIApplication.shared.applicationState != .active {
      await notificationManager.notifyQuickReply(deviceID: finishedDevice)
    }
  }

  func setLiveActivityEnabled(_ enabled: Bool) {
    liveActivityEnabled = enabled
    defaults.set(enabled, forKey: DefaultsKey.liveActivityEnabled)
    updateLiveActivity()
  }

  private func updateLiveActivity() {
    liveActivityManager.schedule(report: selectedReport, enabled: liveActivityEnabled && !isFixtureMode)
  }

  func dismissWriteError() {
    writeError = nil
  }

  func refreshNotificationStatus() async {
    guard !isFixtureMode else {
      notificationStatus = .notDetermined
      return
    }
    notificationStatus = await notificationManager.authorizationStatus()
  }

  func setRecapAlerts(_ enabled: Bool) {
    guard !isFixtureMode else { return }
    recapAlertsEnabled = enabled
    defaults.set(enabled, forKey: PhoneNotificationManager.recapKey)
    Task { await updateNotificationAuthorizationIfNeeded(enabling: enabled) }
  }

  func setNewReplyAlerts(_ enabled: Bool) {
    guard !isFixtureMode else {
      newReplyAlertsEnabled = false
      return
    }
    newReplyAlertsEnabled = enabled
    defaults.set(enabled, forKey: DefaultsKey.newAlertsEnabled)
    Task { @MainActor in
      await updateNotificationAuthorizationIfNeeded(enabling: enabled)
      notificationManager.sync(
        state: state,
        newAlertsEnabled: newReplyAlertsEnabled,
        remindersEnabled: remindersEnabled
      )
    }
  }

  func setReminders(_ enabled: Bool) {
    guard !isFixtureMode else {
      remindersEnabled = false
      return
    }
    remindersEnabled = enabled
    defaults.set(enabled, forKey: DefaultsKey.remindersEnabled)
    Task { @MainActor in
      await updateNotificationAuthorizationIfNeeded(enabling: enabled)
      notificationManager.sync(
        state: state,
        newAlertsEnabled: newReplyAlertsEnabled,
        remindersEnabled: remindersEnabled
      )
    }
  }

  func setContextAlerts(_ enabled: Bool) {
    guard !isFixtureMode else { return }
    contextAlertsEnabled = enabled
    defaults.set(enabled, forKey: PhoneNotificationManager.contextAlertsKey)
    Task { @MainActor in
      await updateNotificationAuthorizationIfNeeded(enabling: enabled)
      notificationManager.sync(
        state: state,
        newAlertsEnabled: newReplyAlertsEnabled,
        remindersEnabled: remindersEnabled
      )
    }
  }

  func refresh(reason: PhoneRefreshReason) async {
    if let existing = activeRefreshTask {
      if reason == .manual || reason == .remoteNotification || reason == .accountChanged {
        needsFollowUpRefresh = true
      }
      await existing.value
      return
    }

    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.performRefresh(reason: reason)
    }
    activeRefreshTask = task
    await task.value
    activeRefreshTask = nil

    if needsFollowUpRefresh {
      needsFollowUpRefresh = false
      await refresh(reason: .foreground)
    }
  }

  func handleRemoteNotification() async -> UIBackgroundFetchResult {
    guard !isFixtureMode else { return .noData }
    let before = syncedState
    await refresh(reason: .remoteNotification)
    if syncIssue != nil {
      return .failed
    }
    return syncedState != before ? .newData : .noData
  }

  let recapPreview = RecapPreview()
  private var recapDownloads = [UUID: Task<URL, Error>]()

  private var recapDirectory: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CodemonRecaps", isDirectory: true)
  }

  func markRecapOpened(_ id: UUID) {
    guard openedRecaps.insert(id.uuidString).inserted else { return }
    if !isFixtureMode { defaults.set(Array(openedRecaps), forKey: "recap.openedIDs") }
  }

  func prepareRecap(_ file: RecapFile) async {
    guard openRecap == nil, let url = try? await localRecap(file),
      !Task.isCancelled, openRecap == nil else { return }
    recapPreview.prepare(url)
  }

  func localRecap(_ file: RecapFile) async throws -> URL {
    guard file.validMonth else { throw SyncError.corruptPayload }
    let url = recapDirectory.appendingPathComponent(file.id.uuidString).appendingPathComponent(file.filename)
    if FileManager.default.fileExists(atPath: url.path) { return url }
    guard let account = defaults.string(forKey: DefaultsKey.accountRecordName), !isFixtureMode
    else { throw SyncError.noAccount }
    if let pending = recapDownloads[file.id] { return try await pending.value }
    let task = Task {
      try await RecapCloud.download(file, to: url, accountID: account)
      return url
    }
    recapDownloads[file.id] = task
    defer {
      if recapDownloads[file.id] == task { recapDownloads[file.id] = nil }
    }
    return try await task.value
  }

  func handleNotificationTap(deviceID: String?, recapID: UUID? = nil) {
    if let deviceID, state.devices[deviceID] != nil {
      selectedDeviceID = deviceID
    }
    func presentRecap() -> Bool {
      guard let recapID, let deviceID, let files = state.devices[deviceID]?.recap?.files,
        let file = files.first(where: { $0.id == recapID }) else { return false }
      openRecap = RecapSelection(file: file, history: files)
      return true
    }
    let opened = presentRecap()
    Task { @MainActor in
      await refresh(reason: .foreground)
      if !opened { _ = presentRecap() }
    }
  }

  func markRead(deviceID: String, ids: Set<String>) {
    guard !ids.isEmpty else { return }
    writeError = nil

    let token = UUID()
    pendingReads.append(PendingRead(token: token, deviceID: deviceID, ids: ids))
    recomputeDisplayedState()

    if !isFixtureMode {
      notificationManager.sync(
        state: state,
        newAlertsEnabled: newReplyAlertsEnabled,
        remindersEnabled: remindersEnabled
      )
    }

    let prior = markReadChain
    markReadChain = Task { @MainActor [weak self] in
      await prior?.value
      guard let self else { return }
      do {
        let updated = try await SyncStore.markRead(deviceID: deviceID, ids: ids)
        self.pendingReads.removeAll { $0.token == token }
        self.syncedState = updated
        self.lastFetchedAt = Date()
        self.recomputeDisplayedState()
        self.persistCachedState()
        if !self.isFixtureMode {
          self.notificationManager.sync(
            state: self.state,
            newAlertsEnabled: self.newReplyAlertsEnabled,
            remindersEnabled: self.remindersEnabled
          )
          WidgetCenter.shared.reloadAllTimelines()
        }
      } catch {
        if !self.isFixtureMode { self.reviewGate.recordSyncFailure() }
        self.pendingReads.removeAll { $0.token == token }
        self.recomputeDisplayedState()
        if !self.isFixtureMode, self.isNotAuthenticatedError(error) {
          self.accountStatus = .noAccount
          self.clearAccountScopedCache()
          self.syncIssue = nil
          return
        }
        if !self.isFixtureMode, self.isRestrictedError(error) {
          self.accountStatus = .restricted
          self.clearAccountScopedCache()
          self.syncIssue = nil
          return
        }
        self.writeError = self.describeWriteError(error)
        if !self.isFixtureMode {
          self.notificationManager.sync(
            state: self.state,
            newAlertsEnabled: self.newReplyAlertsEnabled,
            remindersEnabled: self.remindersEnabled
          )
        }
      }
    }
  }

  // MARK: - Private Sync & Account Lifecycle

  private func performRefresh(reason: PhoneRefreshReason) async {
    isRefreshing = true
    defer {
      isRefreshing = false
      isLoading = false
    }

    if isFixtureMode {
      accountStatus = .fixture
      do {
        let fetched = try await SyncStore.fetch()
        syncedState = fetched
        lastFetchedAt = Date()
        syncIssue = nil
        recomputeDisplayedState()
      } catch {
        syncIssue = .fixture(error.localizedDescription)
      }
      return
    }

    await refreshNotificationStatus()

    let accountReady = await verifyAccountAndClearIfChanged()
    guard accountReady else {
      reviewGate.recordSyncFailure()
      return
    }

    await ensureSubscribedIfNeeded()

    let previousSynced = syncedState
    do {
      let fetched = try await SyncStore.fetch()
      syncedState = fetched
      lastSuccessfulFetch = Date()
      lastFetchedAt = lastSuccessfulFetch
      syncIssue = nil
      recomputeDisplayedState()
      persistCachedState()

      // Start the transfer during sync, including background notification wakes.
      // Opening the same month joins this task. Alerts never wait on the file.
      if let file = selectedReport?.recap?.latestFile {
        Task { _ = try? await self.localRecap(file) }
      }
      await checkQuickReplies()
      if reason == .remoteNotification {
        await notificationManager.syncAndWait(
          state: state,
          newAlertsEnabled: newReplyAlertsEnabled,
          remindersEnabled: remindersEnabled
        )
      } else {
        notificationManager.sync(
          state: state,
          newAlertsEnabled: newReplyAlertsEnabled,
          remindersEnabled: remindersEnabled
        )
      }

      if fetched != previousSynced || reason == .manual || reason == .remoteNotification {
        WidgetCenter.shared.reloadAllTimelines()
      }
    } catch {
      reviewGate.recordSyncFailure()
      if isNotAuthenticatedError(error) {
        accountStatus = .noAccount
        syncIssue = nil
        clearAccountScopedCache()
      } else if isRestrictedError(error) {
        accountStatus = .restricted
        syncIssue = nil
        clearAccountScopedCache()
      } else if isAccountTemporarilyUnavailableError(error) {
        accountStatus = .temporarilyUnavailable
        syncIssue = classifySyncError(error)
      } else {
        syncIssue = classifySyncError(error)
      }
    }
  }

  private func handleAccountChanged() async {
    guard !isFixtureMode else { return }
    // Re-verify immediately; any sign-out or account switch wipes cached state.
    let container = CKContainer(identifier: Self.cloudKitContainerID)
    do {
      let status = try await container.accountStatus()
      guard status == .available || status == .temporarilyUnavailable else {
        accountStatus = mapAccountStatus(status)
        if status == .noAccount || status == .restricted {
          clearAccountScopedCache()
        }
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        isLoading = false
        return
      }
      let recordID = try await container.userRecordID()
      let currentID = recordID.recordName
      guard !currentID.isEmpty else {
        accountStatus = .temporarilyUnavailable
        hasVerifiedAccountThisLaunch = true
        syncIssue = classifySyncError(SyncError.temporarilyUnavailable)
        isLoading = false
        return
      }
      let previousID = defaults.string(forKey: DefaultsKey.accountRecordName)
      if previousID != currentID {
        clearAccountScopedCache()
        defaults.set(currentID, forKey: DefaultsKey.accountRecordName)
      }
      accountStatus = .available
      hasVerifiedAccountThisLaunch = true
      await refresh(reason: .accountChanged)
    } catch {
      if isNotAuthenticatedError(error) {
        accountStatus = .noAccount
        clearAccountScopedCache()
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        isLoading = false
      } else if isRestrictedError(error) {
        accountStatus = .restricted
        clearAccountScopedCache()
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        isLoading = false
      } else {
        await refresh(reason: .accountChanged)
      }
    }
  }

  private func verifyAccountAndClearIfChanged() async -> Bool {
    let container = CKContainer(identifier: Self.cloudKitContainerID)
    let isTemporarilyUnavailable: Bool
    do {
      let status = try await container.accountStatus()
      let mapped = mapAccountStatus(status)
      accountStatus = mapped

      switch status {
      case .available:
        isTemporarilyUnavailable = false
      case .temporarilyUnavailable:
        isTemporarilyUnavailable = true
      case .noAccount, .restricted:
        clearAccountScopedCache()
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        return false
      case .couldNotDetermine:
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        return false
      @unknown default:
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        return false
      }
    } catch {
      if isNetworkError(error) {
        if accountStatus == .checking {
          accountStatus = .available
        }
        hasVerifiedAccountThisLaunch = true
        syncIssue = .offline
        return false
      }
      accountStatus = .couldNotDetermine
      hasVerifiedAccountThisLaunch = true
      syncIssue = classifySyncError(error)
      return false
    }

    do {
      let userRecord = try await container.userRecordID()
      let currentID = userRecord.recordName
      guard !currentID.isEmpty else {
        accountStatus = .temporarilyUnavailable
        hasVerifiedAccountThisLaunch = true
        syncIssue = classifySyncError(SyncError.temporarilyUnavailable)
        return false
      }
      let savedID = defaults.string(forKey: DefaultsKey.accountRecordName)
      if let savedID, savedID != currentID {
        clearAccountScopedCache()
      } else if savedID == nil,
        !syncedState.devices.isEmpty || defaults.data(forKey: DefaultsKey.cachedState) != nil
      {
        clearAccountScopedCache()
      }
      defaults.set(currentID, forKey: DefaultsKey.accountRecordName)
      accountStatus = .available
      hasVerifiedAccountThisLaunch = true
      return true
    } catch {
      if isNotAuthenticatedError(error) {
        accountStatus = .noAccount
        clearAccountScopedCache()
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        return false
      }
      if isRestrictedError(error) {
        accountStatus = .restricted
        clearAccountScopedCache()
        hasVerifiedAccountThisLaunch = true
        syncIssue = nil
        return false
      }
      if isNetworkError(error) {
        // Offline while previously signed in: preserve cached snapshot and report offline honestly.
        hasVerifiedAccountThisLaunch = true
        syncIssue = .offline
        return false
      }
      if isTemporarilyUnavailable {
        accountStatus = .temporarilyUnavailable
        hasVerifiedAccountThisLaunch = true
        syncIssue = classifySyncError(SyncError.temporarilyUnavailable)
        return false
      }
      // Continue to fetch so SyncStore surfaces any specific CloudKit error.
      hasVerifiedAccountThisLaunch = true
      return true
    }
  }

  private func ensureSubscribedIfNeeded() async {
    guard !isFixtureMode else { return }
    if !registeredForRemoteNotifications {
      UIApplication.shared.registerForRemoteNotifications()
      registeredForRemoteNotifications = true
    }
    guard !subscriptionActive else { return }
    do {
      try await SyncStore.subscribe()
      subscriptionActive = true
    } catch {
      subscriptionActive = false
    }
  }

  private func updateNotificationAuthorizationIfNeeded(enabling: Bool) async {
    guard !isFixtureMode else { return }
    let current = await notificationManager.authorizationStatus()
    if enabling && current == .notDetermined {
      notificationStatus = await notificationManager.requestAuthorization()
    } else {
      notificationStatus = current
    }
  }

  private func clearAccountScopedCache() {
    openRecap = nil
    for task in recapDownloads.values { task.cancel() }
    recapDownloads.removeAll()
    recapPreview.clear()
    openedRecaps.removeAll()
    defaults.removeObject(forKey: "recap.openedIDs")
    try? FileManager.default.removeItem(at: recapDirectory)
    liveActivityManager.schedule(report: nil, enabled: false)
    for deviceID in state.devices.keys {
      try? QuickReplyKey.remove(deviceID: deviceID)
    }
    trackedReplies = [:]
    syncedState = SyncState()
    pendingReads.removeAll()
    state = SyncState()
    selectedDeviceID = nil
    lastFetchedAt = nil
    writeError = nil
    subscriptionActive = false

    defaults.removeObject(forKey: DefaultsKey.cachedState)
    defaults.removeObject(forKey: DefaultsKey.selectedDeviceID)
    defaults.removeObject(forKey: DefaultsKey.lastFetchedAt)
    defaults.removeObject(forKey: DefaultsKey.accountRecordName)

    notificationManager.clearAll()
    WidgetCenter.shared.reloadAllTimelines()
  }

  private func loadCachedState() {
    if let data = defaults.data(forKey: DefaultsKey.cachedState),
      let decoded = try? JSONDecoder().decode(SyncState.self, from: data)
    {
      syncedState = decoded
      state = decoded
    }
    if let savedDevice = defaults.string(forKey: DefaultsKey.selectedDeviceID) {
      selectedDeviceID = savedDevice
    }
    if let savedDate = defaults.object(forKey: DefaultsKey.lastFetchedAt) as? Date {
      lastFetchedAt = savedDate
    }
    reconcileSelectedDevice()
  }

  private func persistCachedState() {
    guard !isFixtureMode else { return }
    if let data = try? JSONEncoder().encode(syncedState) {
      defaults.set(data, forKey: DefaultsKey.cachedState)
    }
    if let lastFetchedAt {
      defaults.set(lastFetchedAt, forKey: DefaultsKey.lastFetchedAt)
    }
  }

  private func recomputeDisplayedState() {
    var computed = syncedState
    for op in pendingReads {
      computed = computed.applyingReads(deviceID: op.deviceID, ids: op.ids)
    }
    state = computed
    reconcileSelectedDevice()
    updateLiveActivity()
  }

  private func reconcileSelectedDevice() {
    if let current = selectedDeviceID, state.devices[current] != nil {
      return
    }
    if let freshest = state.devices.values.max(by: { lhs, rhs in
      if lhs.updated != rhs.updated {
        return lhs.updated < rhs.updated
      }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
    }) {
      selectedDeviceID = freshest.id
    } else {
      selectedDeviceID = nil
    }
  }

  private func mapAccountStatus(_ status: CKAccountStatus) -> CloudAccountState {
    switch status {
    case .available: return .available
    case .noAccount: return .noAccount
    case .restricted: return .restricted
    case .temporarilyUnavailable: return .temporarilyUnavailable
    case .couldNotDetermine: return .couldNotDetermine
    @unknown default: return .couldNotDetermine
    }
  }

  private func isNotAuthenticatedError(_ error: Error) -> Bool {
    if let syncError = error as? SyncError, syncError == .noAccount {
      return true
    }
    if let ck = error as? CKError, ck.code == .notAuthenticated {
      return true
    }
    return false
  }

  private func isRestrictedError(_ error: Error) -> Bool {
    if let syncError = error as? SyncError, syncError == .restricted {
      return true
    }
    if let ck = error as? CKError,
      ck.code == .permissionFailure || ck.code == .managedAccountRestricted
    {
      return true
    }
    return false
  }

  private func isAccountTemporarilyUnavailableError(_ error: Error) -> Bool {
    if let syncError = error as? SyncError, syncError == .temporarilyUnavailable {
      return true
    }
    if let ck = error as? CKError, ck.code == .accountTemporarilyUnavailable {
      return true
    }
    return false
  }

  private func isNetworkError(_ error: Error) -> Bool {
    if let syncError = error as? SyncError, syncError == .offline {
      return true
    }
    if let ck = error as? CKError {
      return ck.code == .networkUnavailable || ck.code == .networkFailure
    }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .notConnectedToInternet, .networkConnectionLost, .timedOut,
        .cannotFindHost, .cannotConnectToHost, .dataNotAllowed:
        return true
      default:
        return false
      }
    }
    return false
  }

  private func classifySyncError(_ error: Error) -> SyncIssue {
    if isFixtureMode {
      return .fixture(error.localizedDescription)
    }
    if isNetworkError(error) {
      return .offline
    }
    if let syncError = error as? SyncError {
      switch syncError {
      case .offline:
        return .offline
      case .quotaExceeded:
        return .cloudKit("Your iCloud storage is full.")
      case .temporarilyUnavailable:
        return .cloudKit("iCloud is temporarily unavailable on this device.")
      case .conflictExhausted:
        return .cloudKit("Sync conflict while updating iCloud. Pull to refresh.")
      case .corruptPayload:
        return .cloudKit("Received unreadable sync data from iCloud.")
      case .notConfigured:
        return .cloudKit("iCloud sync requires a signed CloudKit build.")
      case .noAccount:
        return .cloudKit("Sign in to iCloud in Settings.")
      case .restricted:
        return .cloudKit("iCloud access is restricted on this device.")
      case .cloudKit(let detail):
        return .cloudKit(detail)
      }
    }
    if let ck = error as? CKError {
      switch ck.code {
      case .serviceUnavailable, .requestRateLimited, .zoneBusy:
        return .cloudKit("iCloud is temporarily busy. Pull to refresh in a moment.")
      case .quotaExceeded:
        return .cloudKit("Your iCloud storage is full.")
      case .accountTemporarilyUnavailable:
        return .cloudKit("iCloud is temporarily unavailable on this device.")
      default:
        return .cloudKit(ck.localizedDescription)
      }
    }
    return .cloudKit(error.localizedDescription)
  }

  private func describeWriteError(_ error: Error) -> String {
    if isNetworkError(error) {
      return "Offline — couldn't send read acknowledgement to Mac."
    }
    if let syncError = error as? SyncError {
      switch syncError {
      case .quotaExceeded:
        return "Couldn't save read acknowledgement because iCloud storage is full."
      case .conflictExhausted:
        return "Sync conflict — tap Mark Read again to retry."
      default:
        return "Couldn't mark replies as read: \(syncError.localizedDescription)"
      }
    }
    if let ck = error as? CKError, ck.code == .quotaExceeded {
      return "Couldn't save read acknowledgement because iCloud storage is full."
    }
    return "Couldn't mark replies as read: \(error.localizedDescription)"
  }
}

// A foreground session without a background transition suggests an unexpected exit.
// iOS may also terminate the process for reasons other than a crash.
final class ReviewGate {
  private let defaults: UserDefaults
  private var inForeground = false

  init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  func enterForeground() {
    guard !inForeground else { return }
    inForeground = true
    if defaults.bool(forKey: "review.foreground") {
      defaults.set(0, forKey: "review.activeDays")
      defaults.removeObject(forKey: "review.lastActiveDay")
    }
    defaults.set(true, forKey: "review.foreground")
  }

  func enterBackground() {
    guard inForeground else { return }
    inForeground = false
    defaults.set(false, forKey: "review.foreground")
  }

  func recordSyncFailure(now: Date = Date()) {
    deferReviews(until: now.addingTimeInterval(86400))
  }

  private func deferReviews(until date: Date) {
    let deadline = max(date.timeIntervalSince1970, defaults.double(forKey: "review.resumeAt"))
    defaults.set(deadline, forKey: "review.resumeAt")
  }

  func allowsRequest(now: Date = Date()) -> Bool {
    inForeground && now.timeIntervalSince1970 >= defaults.double(forKey: "review.resumeAt")
  }
}
