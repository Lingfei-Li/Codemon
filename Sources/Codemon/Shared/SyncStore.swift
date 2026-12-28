import Foundation

#if CLOUDKIT_BUILD
  import CloudKit
#endif

enum SyncError: Error, LocalizedError, Equatable {
  case notConfigured
  case noAccount
  case restricted
  case temporarilyUnavailable
  case offline
  case quotaExceeded
  case conflictExhausted
  case corruptPayload
  case cloudKit(String)

  var errorDescription: String? {
    switch self {
    case .notConfigured: return "Requires signed iCloud build"
    case .noAccount: return "Sign in to iCloud"
    case .restricted: return "iCloud restricted"
    case .temporarilyUnavailable: return "iCloud temporarily unavailable"
    case .offline: return "Offline"
    case .quotaExceeded: return "iCloud storage full"
    case .conflictExhausted: return "Sync conflict, will retry"
    case .corruptPayload: return "Invalid sync data"
    case .cloudKit(let message): return message
    }
  }
}

struct SyncPublishResult: Equatable {
  let state: SyncState
  let acknowledged: Set<String>
}

struct SyncPayload: Codable, Equatable {
  var devices: [String: MacReport] = [:]
  var acknowledged: [String: [String: Date]] = [:]

  static let ackGraceInterval: TimeInterval = 600
  static let ackMaxAge: TimeInterval = 7 * 86400
  static let ackMaxEntriesPerDevice = 500

  var state: SyncState { SyncState(devices: devices) }

  init(devices: [String: MacReport] = [:], acknowledged: [String: [String: Date]] = [:]) {
    self.devices = devices
    self.acknowledged = acknowledged
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    devices = try container.decodeIfPresent([String: MacReport].self, forKey: .devices) ?? [:]
    acknowledged =
      try container.decodeIfPresent([String: [String: Date]].self, forKey: .acknowledged) ?? [:]
  }

  func acknowledgedIDs(for deviceID: String) -> Set<String> {
    acknowledged[deviceID].map { Set($0.keys) } ?? []
  }

  func applyingReads(deviceID: String, ids: Set<String>, at now: Date = Date()) -> SyncPayload {
    guard !ids.isEmpty else { return self }
    var next = self
    next.devices = state.applyingReads(deviceID: deviceID, ids: ids).devices
    var deviceAcks = next.acknowledged[deviceID] ?? [:]
    for id in ids {
      if let existing = deviceAcks[id] {
        deviceAcks[id] = max(existing, now)
      } else {
        deviceAcks[id] = now
      }
    }
    let kept = Self.trimmedAcks(deviceAcks, keepWithinGrace: false, keeping: [], now: now)
    if kept.isEmpty {
      next.acknowledged.removeValue(forKey: deviceID)
    } else {
      next.acknowledged[deviceID] = kept
    }
    return next
  }

  func mergingReport(_ report: MacReport, at now: Date = Date()) -> (
    payload: SyncPayload, acknowledgedIDs: Set<String>
  ) {
    var next = self
    let rawReplyIDs = Set(report.activities.flatMap { $0.replies.keys })
    let deviceAcks = next.acknowledged[report.id] ?? [:]
    let allAckIDs = Set(deviceAcks.keys)

    var single = SyncState(devices: [report.id: report])
    if !allAckIDs.isEmpty {
      single = single.applyingReads(deviceID: report.id, ids: allAckIDs)
    }
    if let mergedReport = single.devices[report.id] {
      next.devices[report.id] = mergedReport
    }

    let kept = Self.trimmedAcks(deviceAcks, keepWithinGrace: true, keeping: rawReplyIDs, now: now)
    if kept.isEmpty {
      next.acknowledged.removeValue(forKey: report.id)
    } else {
      next.acknowledged[report.id] = kept
    }
    return (next, allAckIDs)
  }

  private static func trimmedAcks(
    _ acks: [String: Date],
    keepWithinGrace: Bool,
    keeping activeIDs: Set<String>,
    now: Date
  ) -> [String: Date] {
    let filtered = acks.filter { id, date in
      let age = now.timeIntervalSince(date)
      if age > ackMaxAge { return false }
      if !keepWithinGrace { return true }
      if activeIDs.contains(id) { return true }
      return age <= ackGraceInterval
    }
    guard filtered.count > ackMaxEntriesPerDevice else { return filtered }
    let newest = filtered.sorted { $0.value > $1.value }.prefix(ackMaxEntriesPerDevice)
    return Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
  }
}

enum SyncCoding {
  static func encode<T: Encodable>(_ value: T, prettyPrinted: Bool = false) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
    return try encoder.encode(value)
  }

  static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let container = try decoder.singleValueContainer()
      if let seconds = try? container.decode(Double.self) {
        return Date(timeIntervalSinceReferenceDate: seconds)
      }
      if let raw = try? container.decode(String.self) {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) { return date }
      }
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Unsupported date representation")
    }
    return try decoder.decode(type, from: data)
  }
}

struct SyncStoredRecord {
  var data: Data?
  var token: AnyObject?
}

enum SyncBackendFailure: Error {
  case conflict(serverRecord: SyncStoredRecord?)
  case retryable(after: TimeInterval, underlying: SyncError)
}

protocol SyncRecordBackend: AnyObject {
  func accountToken() async throws -> String
  func fetchRecord() async throws -> SyncStoredRecord?
  func saveRecord(_ record: SyncStoredRecord) async throws -> SyncStoredRecord
  func subscribe(accountToken: String) async throws
}

actor SyncRecordEngine {
  private let backend: SyncRecordBackend
  private let maxAttempts: Int
  private let now: () -> Date

  init(
    backend: SyncRecordBackend,
    maxAttempts: Int = 6,
    now: @escaping () -> Date = Date.init
  ) {
    self.backend = backend
    self.maxAttempts = max(1, maxAttempts)
    self.now = now
  }

  func fetch() async throws -> SyncState {
    try await fetchPayload().state
  }

  func pullAcknowledged(deviceID: String) async throws -> Set<String> {
    try await fetchPayload().acknowledgedIDs(for: deviceID)
  }

  func markRead(deviceID: String, ids: Set<String>) async throws -> SyncState {
    guard !ids.isEmpty else { return try await fetch() }
    return try await mutate { payload, timestamp in
      let next = payload.applyingReads(deviceID: deviceID, ids: ids, at: timestamp)
      return (next, next.state, next != payload)
    }
  }

  func publish(_ report: MacReport) async throws -> SyncPublishResult {
    try await mutate { payload, timestamp in
      let merged = payload.mergingReport(report, at: timestamp)
      return (
        merged.payload,
        SyncPublishResult(state: merged.payload.state, acknowledged: merged.acknowledgedIDs),
        true
      )
    }
  }

  func subscribe() async throws {
    let account = try await backend.accountToken()
    try await backend.subscribe(accountToken: account)
  }

  private func fetchPayload() async throws -> SyncPayload {
    let accountAtStart = try await backend.accountToken()
    let record = try await backend.fetchRecord()
    let accountAtEnd = try await backend.accountToken()
    guard accountAtStart == accountAtEnd else { throw SyncError.temporarilyUnavailable }
    return try decodePayload(from: record?.data)
  }

  private func decodePayload(from data: Data?) throws -> SyncPayload {
    guard let data, !data.isEmpty else { return SyncPayload() }
    do {
      return try SyncCoding.decode(SyncPayload.self, from: data)
    } catch {
      throw SyncError.corruptPayload
    }
  }

  private func mutate<T>(
    _ transform: (SyncPayload, Date) -> (payload: SyncPayload, result: T, shouldSave: Bool)
  ) async throws -> T {
    try await Self.transact(backend: backend, maxAttempts: maxAttempts) { data in
      let (payload, result, shouldSave) = transform(try decodePayload(from: data), now())
      return (shouldSave ? try SyncCoding.encode(payload) : nil, result)
    }
  }

  // Reapply the mutation to the latest server record on a conflict. A nil
  // replacement is a read-only operation (including an already claimed reply).
  static func transact<T>(
    backend: SyncRecordBackend, maxAttempts: Int = 6,
    transform: (Data?) throws -> (replacement: Data?, result: T)
  ) async throws -> T {
    let accountAtStart = try await backend.accountToken()
    var record = try await backend.fetchRecord()
    for attempt in 0..<maxAttempts {
      try Task.checkCancellation()
      let currentAccount = try await backend.accountToken()
      guard currentAccount == accountAtStart else { throw SyncError.temporarilyUnavailable }
      let (replacement, result) = try transform(record?.data)
      guard let encoded = replacement else { return result }

      var candidate = record ?? SyncStoredRecord(data: nil, token: nil)
      candidate.data = encoded
      do {
        _ = try await backend.saveRecord(candidate)
        let accountAtEnd = try await backend.accountToken()
        guard accountAtEnd == accountAtStart else { throw SyncError.temporarilyUnavailable }
        return result
      } catch SyncBackendFailure.conflict(let serverRecord) {
        if let serverRecord {
          record = serverRecord
        } else {
          record = try await backend.fetchRecord()
        }
      } catch SyncBackendFailure.retryable(let delay, let underlying) {
        guard attempt + 1 < maxAttempts else { throw underlying }
        let clamped = max(0.05, min(delay, 2.0))
        try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
        record = try await backend.fetchRecord()
      }
    }
    throw SyncError.conflictExhausted
  }
}

actor FixtureFileStore {
  private let url: URL

  init(url: URL) {
    self.url = url
  }

  func fetch() throws -> SyncState {
    guard FileManager.default.fileExists(atPath: url.path) else { return SyncState() }
    let data = try Data(contentsOf: url)
    guard !data.isEmpty else { return SyncState() }
    do {
      return try SyncCoding.decode(SyncState.self, from: data)
    } catch {
      throw SyncError.corruptPayload
    }
  }

  func markRead(deviceID: String, ids: Set<String>) throws -> SyncState {
    let current = try fetch()
    guard !ids.isEmpty else { return current }
    let updated = current.applyingReads(deviceID: deviceID, ids: ids)
    if updated != current {
      try writeAtomic(updated)
    }
    return updated
  }

  func publish(_ report: MacReport) throws -> SyncPublishResult {
    var state = try fetch()
    state.devices[report.id] = report
    try writeAtomic(state)
    return SyncPublishResult(state: state, acknowledged: [])
  }

  private func writeAtomic(_ state: SyncState) throws {
    let dir = url.deletingLastPathComponent()
    if !FileManager.default.fileExists(atPath: dir.path) {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    let data = try SyncCoding.encode(state, prettyPrinted: true)
    try data.write(to: url, options: .atomic)
  }
}

#if targetEnvironment(simulator)
  private enum SimulatorFixtureTransport {
    static var isEnabled: Bool {
      ProcessInfo.processInfo.arguments.contains("-CodemonFixture")
    }

    static let shared: FixtureFileStore = {
      let docs =
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
      return FixtureFileStore(url: docs.appendingPathComponent("dashboard.json"))
    }()
  }
#endif

#if CLOUDKIT_BUILD
  final class CloudKitRecordBackend: SyncRecordBackend {
    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }
    private let recordID: CKRecord.ID
    private let lock = NSLock()
    private var cachedAccountID: String?
    private var subscribedAccountID: String?
    private var accountObserver: NSObjectProtocol?

    init(recordName: String = SyncStore.recordName) {
      self.recordID = CKRecord.ID(recordName: recordName)
      self.container = CKContainer(identifier: SyncStore.containerIdentifier)
      self.accountObserver = NotificationCenter.default.addObserver(
        forName: .CKAccountChanged, object: nil, queue: nil
      ) { [weak self] _ in
        self?.resetAccountCache()
      }
    }

    deinit {
      if let accountObserver {
        NotificationCenter.default.removeObserver(accountObserver)
      }
    }

    func resetAccountCache() {
      lock.withLock {
        cachedAccountID = nil
        subscribedAccountID = nil
      }
    }

    private func recordAccountToken(_ token: String) {
      lock.withLock {
        if cachedAccountID != token {
          cachedAccountID = token
          subscribedAccountID = nil
        }
      }
    }

    private func isSubscribed(to accountToken: String) -> Bool {
      lock.withLock { subscribedAccountID == accountToken }
    }

    private func markSubscribed(to accountToken: String) {
      lock.withLock {
        if cachedAccountID == accountToken {
          subscribedAccountID = accountToken
        }
      }
    }

    func accountToken() async throws -> String {
      let status: CKAccountStatus
      do {
        status = try await container.accountStatus()
      } catch {
        resetAccountCache()
        throw Self.mapError(error)
      }
      let isTemporarilyUnavailable: Bool
      switch status {
      case .available:
        isTemporarilyUnavailable = false
      case .temporarilyUnavailable:
        isTemporarilyUnavailable = true
      case .noAccount:
        resetAccountCache()
        throw SyncError.noAccount
      case .restricted:
        resetAccountCache()
        throw SyncError.restricted
      case .couldNotDetermine:
        resetAccountCache()
        throw SyncError.temporarilyUnavailable
      @unknown default:
        resetAccountCache()
        throw SyncError.temporarilyUnavailable
      }

      let recordID: CKRecord.ID
      do {
        recordID = try await container.userRecordID()
      } catch {
        resetAccountCache()
        let mapped = Self.mapError(error)
        if isTemporarilyUnavailable, mapped != .noAccount, mapped != .restricted {
          throw SyncError.temporarilyUnavailable
        }
        throw mapped
      }
      let token = recordID.recordName
      guard !token.isEmpty else {
        resetAccountCache()
        throw SyncError.temporarilyUnavailable
      }
      recordAccountToken(token)
      return token
    }

    func fetchRecord() async throws -> SyncStoredRecord? {
      do {
        let record = try await database.record(for: recordID)
        return SyncStoredRecord(data: record[SyncStore.payloadKey] as? Data, token: record)
      } catch let error as CKError where error.code == .unknownItem {
        return nil
      } catch {
        throw mapAndResetIfNeeded(error)
      }
    }

    func saveRecord(_ stored: SyncStoredRecord) async throws -> SyncStoredRecord {
      let record =
        (stored.token as? CKRecord)
        ?? CKRecord(recordType: SyncStore.recordType, recordID: recordID)
      record[SyncStore.payloadKey] = stored.data as CKRecordValue?
      do {
        let saved = try await database.save(record)
        return SyncStoredRecord(data: saved[SyncStore.payloadKey] as? Data, token: saved)
      } catch let error as CKError where error.code == .serverRecordChanged {
        let serverRecord = error.serverRecord.map {
          SyncStoredRecord(data: $0[SyncStore.payloadKey] as? Data, token: $0)
        }
        throw SyncBackendFailure.conflict(serverRecord: serverRecord)
      } catch let error as CKError
        where [.zoneBusy, .serviceUnavailable, .requestRateLimited].contains(error.code)
      {
        throw SyncBackendFailure.retryable(
          after: error.retryAfterSeconds ?? 0.5, underlying: Self.mapError(error))
      } catch {
        throw mapAndResetIfNeeded(error)
      }
    }

    func subscribe(accountToken: String) async throws {
      if isSubscribed(to: accountToken) { return }

      let subscription = CKQuerySubscription(
        recordType: SyncStore.recordType,
        predicate: NSPredicate(value: true),
        subscriptionID: SyncStore.subscriptionID,
        options: [.firesOnRecordCreation, .firesOnRecordUpdate]
      )
      let info = CKSubscription.NotificationInfo()
      info.shouldSendContentAvailable = true
      subscription.notificationInfo = info

      do {
        _ = try await database.save(subscription)
      } catch {
        if (try? await database.subscription(for: SyncStore.subscriptionID)) == nil {
          throw mapAndResetIfNeeded(error)
        }
      }

      markSubscribed(to: accountToken)
    }

    private func mapAndResetIfNeeded(_ error: Error) -> SyncError {
      if let ckError = error as? CKError,
        [.notAuthenticated, .accountTemporarilyUnavailable, .permissionFailure].contains(
          ckError.code)
      {
        resetAccountCache()
      }
      return Self.mapError(error)
    }

    private static func mapError(_ error: Error) -> SyncError {
      if let syncError = error as? SyncError { return syncError }
      guard let ckError = error as? CKError else {
        return .cloudKit(error.localizedDescription)
      }
      switch ckError.code {
      case .notAuthenticated:
        return .noAccount
      case .accountTemporarilyUnavailable:
        return .temporarilyUnavailable
      case .networkUnavailable, .networkFailure:
        return .offline
      case .quotaExceeded:
        return .quotaExceeded
      case .permissionFailure, .managedAccountRestricted:
        return .restricted
      default:
        return .cloudKit(ckError.localizedDescription)
      }
    }
  }

  private enum LiveCloudKit {
    static let engine = SyncRecordEngine(backend: CloudKitRecordBackend())
  }
#endif

enum SyncStore {
  static let containerIdentifier = "iCloud.com.lingfei-li.Codemon"
  static let recordType = "CodemonDashboard"
  static let recordName = "dashboard-v1"
  static let payloadKey = "payload"
  static let subscriptionID = "codemon-dashboard-changes"

  static var isLiveCloudKitAvailable: Bool {
    #if CLOUDKIT_BUILD
      return true
    #else
      return false
    #endif
  }

  static func fetch() async throws -> SyncState {
    #if targetEnvironment(simulator)
      if SimulatorFixtureTransport.isEnabled {
        return try await SimulatorFixtureTransport.shared.fetch()
      }
    #endif
    #if CLOUDKIT_BUILD
      return try await LiveCloudKit.engine.fetch()
    #else
      throw SyncError.notConfigured
    #endif
  }

  static func markRead(deviceID: String, ids: Set<String>) async throws -> SyncState {
    #if targetEnvironment(simulator)
      if SimulatorFixtureTransport.isEnabled {
        return try await SimulatorFixtureTransport.shared.markRead(deviceID: deviceID, ids: ids)
      }
    #endif
    #if CLOUDKIT_BUILD
      return try await LiveCloudKit.engine.markRead(deviceID: deviceID, ids: ids)
    #else
      throw SyncError.notConfigured
    #endif
  }

  static func subscribe() async throws {
    #if targetEnvironment(simulator)
      if SimulatorFixtureTransport.isEnabled {
        return
      }
    #endif
    #if CLOUDKIT_BUILD
      try await LiveCloudKit.engine.subscribe()
    #else
      throw SyncError.notConfigured
    #endif
  }

  static func publish(_ report: MacReport) async throws -> SyncPublishResult {
    #if targetEnvironment(simulator)
      if SimulatorFixtureTransport.isEnabled {
        return try await SimulatorFixtureTransport.shared.publish(report)
      }
    #endif
    #if CLOUDKIT_BUILD
      return try await LiveCloudKit.engine.publish(report)
    #else
      throw SyncError.notConfigured
    #endif
  }

  static func pullAcknowledged(deviceID: String) async throws -> Set<String> {
    #if targetEnvironment(simulator)
      if SimulatorFixtureTransport.isEnabled {
        return []
      }
    #endif
    #if CLOUDKIT_BUILD
      return try await LiveCloudKit.engine.pullAcknowledged(deviceID: deviceID)
    #else
      throw SyncError.notConfigured
    #endif
  }
}
