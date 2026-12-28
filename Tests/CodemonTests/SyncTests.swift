import XCTest

@testable import Codemon

final class SyncTests: XCTestCase {
  private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

  private func sampleReport(
    deviceID: String = "mac-a",
    name: String = "Studio",
    updated: Date? = nil,
    replies: [String: Date]? = nil,
    running: Bool = false
  ) -> MacReport {
    let ts = updated ?? t0
    let replyMap =
      replies
      ?? [
        "Codex/s1/r1": ts,
        "Codex/s1/r2": ts.addingTimeInterval(10),
      ]
    let activity = Activity(
      id: "Codex/s1",
      agent: "Codex",
      title: "Fix sync",
      running: running,
      replies: replyMap
    )
    let activities = (running || !replyMap.isEmpty) ? [activity] : []
    return MacReport(
      id: deviceID,
      name: name,
      updated: ts,
      metrics: [Metric(label: "CPU", fraction: 0.25, detail: "All cores")],
      agents: [
        AgentCount(name: "Codex", running: running ? 1 : 0, unread: replyMap.count, issue: nil),
        AgentCount(name: "Codex · Cloud", running: 0, unread: nil, issue: "Offline"),
      ],
      activities: activities
    )
  }

  private func replyKeys(_ report: MacReport?) -> Set<String> {
    Set(report?.activities.flatMap { $0.replies.keys } ?? [])
  }

  private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
      get { lock.withLock { _value } }
      set { lock.withLock { _value = newValue } }
    }
    func modify<R>(_ body: (inout T) -> R) -> R {
      lock.withLock { body(&_value) }
    }
  }

  // MARK: - SyncState & applyingReads

  func testApplyingReadsRemovesExactReplyIDsAndUpdatesAgentCounts() {
    let macA = sampleReport(deviceID: "mac-a", running: false)
    let macB = sampleReport(
      deviceID: "mac-b",
      name: "Mini",
      replies: ["Codex/s2/r9": t0],
      running: true
    )
    let state = SyncState(devices: ["mac-a": macA, "mac-b": macB])
    XCTAssertEqual(macA.unread, 2)
    XCTAssertEqual(macA.unreadThreadCount, 1)

    // Partial read clears only exact reply ID and decrements agent unread.
    let afterOne = state.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r1"])
    XCTAssertEqual(afterOne.devices["mac-a"]?.unread, 1)
    XCTAssertEqual(afterOne.devices["mac-a"]?.unreadThreadCount, 1)
    XCTAssertEqual(afterOne.devices["mac-a"]?.activities.count, 1)
    XCTAssertEqual(replyKeys(afterOne.devices["mac-a"]), ["Codex/s1/r2"])
    XCTAssertEqual(afterOne.devices["mac-a"]?.agents.first(where: { $0.name == "Codex" })?.unread, 1)
    XCTAssertNil(
      afterOne.devices["mac-a"]?.agents.first(where: { $0.name == "Codex · Cloud" })?.unread)
    // Other device untouched.
    XCTAssertEqual(afterOne.devices["mac-b"], macB)

    // Idempotent when called again with already-removed ID.
    XCTAssertEqual(afterOne.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r1"]), afterOne)

    // Clearing final reply on non-running activity removes activity entirely.
    let afterAll = afterOne.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r2"])
    XCTAssertEqual(afterAll.devices["mac-a"]?.unread, 0)
    XCTAssertEqual(afterAll.devices["mac-a"]?.activities, [])
    XCTAssertEqual(afterAll.devices["mac-a"]?.agents.first(where: { $0.name == "Codex" })?.unread, 0)

    // Clearing final reply on running activity preserves the activity with empty replies.
    let afterRunningRead = afterAll.applyingReads(deviceID: "mac-b", ids: ["Codex/s2/r9"])
    XCTAssertEqual(afterRunningRead.devices["mac-b"]?.unread, 0)
    XCTAssertEqual(afterRunningRead.devices["mac-b"]?.unreadThreadCount, 0)
    XCTAssertEqual(afterRunningRead.devices["mac-b"]?.activities.count, 1)
    XCTAssertEqual(afterRunningRead.devices["mac-b"]?.activities.first?.running, true)
    XCTAssertEqual(afterRunningRead.devices["mac-b"]?.activities.first?.replies, [:])

    // Unknown IDs or unknown devices cause no stale clears.
    XCTAssertEqual(state.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/unknown"]), state)
    XCTAssertEqual(state.applyingReads(deviceID: "missing-mac", ids: ["Codex/s1/r1"]), state)
    XCTAssertEqual(state.applyingReads(deviceID: "mac-a", ids: []), state)
  }

  func testSyncStateCodableCompatibilityAndISO8601Decoding() throws {
    let state = SyncState(devices: ["mac-a": sampleReport()])
    let encoded = try SyncCoding.encode(state)
    let plainDecoded = try JSONDecoder().decode(SyncState.self, from: encoded)
    XCTAssertEqual(plainDecoded, state)

    // Payload with acknowledgments still decodes cleanly as plain SyncState.
    let payload = SyncPayload(
      devices: state.devices,
      acknowledged: ["mac-a": ["Codex/s1/r1": t0]]
    )
    let payloadData = try SyncCoding.encode(payload)
    XCTAssertEqual(try JSONDecoder().decode(SyncState.self, from: payloadData), state)

    // Plain SyncState JSON decodes cleanly as SyncPayload.
    let decodedPayload = try SyncCoding.decode(SyncPayload.self, from: encoded)
    XCTAssertEqual(decodedPayload.state, state)
    XCTAssertTrue(decodedPayload.acknowledged.isEmpty)

    // ISO-8601 dates (with and without fractional seconds) also decode via SyncCoding.
    let isoJSON = """
      {
        "devices": {
          "mac-iso": {
            "id": "mac-iso",
            "name": "Mac",
            "updated": "2026-12-21T05:00:00Z",
            "metrics": [],
            "agents": [],
            "activities": [
              {
                "id": "Codex/1",
                "agent": "Codex",
                "title": "ISO Test",
                "running": false,
                "replies": {
                  "Codex/1/r1": "2026-12-21T05:00:01.250Z"
                }
              }
            ]
          }
        }
      }
      """
    let isoDecoded = try SyncCoding.decode(SyncState.self, from: Data(isoJSON.utf8))
    XCTAssertEqual(isoDecoded.devices["mac-iso"]?.unread, 1)
    XCTAssertNil(isoDecoded.devices["mac-iso"]?.agentLimits)
    XCTAssertNil(isoDecoded.devices["mac-iso"]?.phoneAlertsAllowed)
    XCTAssertNil(isoDecoded.devices["mac-iso"]?.activities.first?.contextWarningPercent)
  }

  // MARK: - SyncPayload Merge & Exact Acknowledgments

  func testPayloadMergePreservesOtherDevicesAndPreventsResurrectionOrStaleClears() {
    let macB = sampleReport(deviceID: "mac-b", name: "Mini", replies: ["Codex/b/1": t0])
    var payload = SyncPayload(devices: ["mac-a": sampleReport(), "mac-b": macB])

    // iPhone acknowledges exact reply r1 on mac-a.
    payload = payload.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r1"], at: t0.addingTimeInterval(20))

    // Before mac-a pulls the ack, mac-a gets a brand new reply r3 and publishes [r1, r2, r3].
    let macANew = sampleReport(
      deviceID: "mac-a",
      updated: t0.addingTimeInterval(30),
      replies: [
        "Codex/s1/r1": t0,
        "Codex/s1/r2": t0.addingTimeInterval(10),
        "Codex/s1/r3": t0.addingTimeInterval(25),
      ]
    )
    let (merged, ackIDs) = payload.mergingReport(macANew, at: t0.addingTimeInterval(30))

    XCTAssertEqual(ackIDs, ["Codex/s1/r1"])
    XCTAssertEqual(merged.devices["mac-b"], macB)
    let remainingKeys = replyKeys(merged.devices["mac-a"])
    XCTAssertEqual(remainingKeys, ["Codex/s1/r2", "Codex/s1/r3"])
    XCTAssertEqual(merged.devices["mac-a"]?.agents.first(where: { $0.name == "Codex" })?.unread, 2)
  }

  func testOfflineMacRetainsMultipleAcksAndPrunesAfterConfirmationGrace() {
    var payload = SyncPayload(devices: ["mac-a": sampleReport()])
    // iPhone marks r1 read, then 30 minutes later (while Mac is offline) marks r2 read.
    payload = payload.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r1"], at: t0)
    payload = payload.applyingReads(
      deviceID: "mac-a", ids: ["Codex/s1/r2"], at: t0.addingTimeInterval(1800))

    XCTAssertEqual(payload.acknowledgedIDs(for: "mac-a"), ["Codex/s1/r1", "Codex/s1/r2"])

    // Mac wakes up 1 hour later still holding r1, r2 plus new r3.
    let wakeReport = sampleReport(
      deviceID: "mac-a",
      updated: t0.addingTimeInterval(3600),
      replies: [
        "Codex/s1/r1": t0,
        "Codex/s1/r2": t0.addingTimeInterval(10),
        "Codex/s1/r3": t0.addingTimeInterval(3590),
      ]
    )
    let (merged, acked) = payload.mergingReport(wakeReport, at: t0.addingTimeInterval(3600))
    XCTAssertEqual(acked, ["Codex/s1/r1", "Codex/s1/r2"])
    XCTAssertEqual(replyKeys(merged.devices["mac-a"]), ["Codex/s1/r3"])

    // Next publish after Mac cleared r1 & r2 locally and past grace window prunes old acks.
    let cleanReport = sampleReport(
      deviceID: "mac-a",
      updated: t0.addingTimeInterval(5000),
      replies: ["Codex/s1/r3": t0.addingTimeInterval(3590)]
    )
    let (pruned, _) = merged.mergingReport(cleanReport, at: t0.addingTimeInterval(5000))
    XCTAssertTrue(pruned.acknowledgedIDs(for: "mac-a").isEmpty)
  }

  // MARK: - SyncRecordEngine Conflict Retry & Account Switches

  func testEngineConflictRetryMergesMacPublishWithConcurrentPhoneMarkRead() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend, now: { self.t0 })

    // Initial publish from Mac A.
    _ = try await engine.publish(sampleReport(deviceID: "mac-a"))

    // Simulate iPhone committing markRead("Codex/s1/r1") right before Mac A's next save.
    backend.beforeNextSave = { currentData in
      let current = try SyncCoding.decode(SyncPayload.self, from: currentData!)
      let phoneUpdated = current.applyingReads(
        deviceID: "mac-a", ids: ["Codex/s1/r1"], at: self.t0.addingTimeInterval(5))
      return try SyncCoding.encode(phoneUpdated)
    }

    // Mac A publishes with stale r1 plus new r3 -> hits conflict, reloads server record, merges!
    let macUpdate = sampleReport(
      deviceID: "mac-a",
      updated: t0.addingTimeInterval(10),
      replies: [
        "Codex/s1/r1": t0,
        "Codex/s1/r2": t0.addingTimeInterval(10),
        "Codex/s1/r3": t0.addingTimeInterval(9),
      ]
    )
    let result = try await engine.publish(macUpdate)

    XCTAssertEqual(backend.conflictCount, 1)
    XCTAssertEqual(result.acknowledged, ["Codex/s1/r1"])
    let finalKeys = replyKeys(result.state.devices["mac-a"])
    XCTAssertEqual(finalKeys, ["Codex/s1/r2", "Codex/s1/r3"])

    let fetched = try await engine.fetch()
    XCTAssertEqual(fetched, result.state)
  }

  func testEngineConflictRetryMergesTwoConcurrentMacs() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend, now: { self.t0 })

    let macA = sampleReport(deviceID: "mac-a", name: "MacBook")
    let macB = sampleReport(deviceID: "mac-b", name: "Mac mini", replies: ["Codex/b/1": t0])

    // While Mac B tries to create initial record, Mac A wins the race first.
    backend.beforeNextSave = { _ in
      let payload = SyncPayload(devices: ["mac-a": macA])
      return try SyncCoding.encode(payload)
    }

    let result = try await engine.publish(macB)
    XCTAssertEqual(backend.conflictCount, 1)
    XCTAssertEqual(Set(result.state.devices.keys), ["mac-a", "mac-b"])
    XCTAssertEqual(result.state.devices["mac-a"], macA)
    XCTAssertEqual(result.state.devices["mac-b"], macB)
  }

  func testEngineConflictRetryMergesConcurrentMarkReads() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend, now: { self.t0 })

    let initial = sampleReport(
      deviceID: "mac-a",
      replies: [
        "Codex/s1/r1": t0,
        "Codex/s1/r2": t0.addingTimeInterval(5),
        "Codex/s1/r3": t0.addingTimeInterval(10),
      ]
    )
    _ = try await engine.publish(initial)

    // Another phone marks r1 read while this phone marks r2 read.
    backend.beforeNextSave = { currentData in
      let current = try SyncCoding.decode(SyncPayload.self, from: currentData!)
      let other = current.applyingReads(deviceID: "mac-a", ids: ["Codex/s1/r1"], at: self.t0)
      return try SyncCoding.encode(other)
    }

    let updated = try await engine.markRead(deviceID: "mac-a", ids: ["Codex/s1/r2"])
    XCTAssertEqual(backend.conflictCount, 1)
    XCTAssertEqual(replyKeys(updated.devices["mac-a"]), ["Codex/s1/r3"])
    let acks = try await engine.pullAcknowledged(deviceID: "mac-a")
    XCTAssertEqual(acks, ["Codex/s1/r1", "Codex/s1/r2"])
  }

  func testEngineAbortsOnAccountSwitchWithoutLeakingData() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend, now: { self.t0 })

    // Seed Account A with a report.
    backend.account = "account-A"
    _ = try await engine.publish(sampleReport(deviceID: "mac-a"))
    let savedBefore = backend.saveCalls

    // Switch account right after fetchRecord during markRead.
    backend.onFetch = {
      backend.account = "account-B"
    }

    do {
      _ = try await engine.markRead(deviceID: "mac-a", ids: ["Codex/s1/r1"])
      XCTFail("Expected account switch to abort mutation")
    } catch let error as SyncError {
      XCTAssertEqual(error, .temporarilyUnavailable)
    }
    XCTAssertEqual(backend.saveCalls, savedBefore, "Must never save across account switch")

    // Account switch during fetch must also abort instead of returning stale data.
    backend.account = "account-A"
    backend.onFetch = {
      backend.account = "account-B"
    }
    do {
      _ = try await engine.fetch()
      XCTFail("Expected account switch to abort fetch")
    } catch let error as SyncError {
      XCTAssertEqual(error, .temporarilyUnavailable)
    }
  }

  func testEngineHandlesRetryableErrorsAndExhaustedConflicts() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend, maxAttempts: 3, now: { self.t0 })

    backend.transientFailuresRemaining = 1
    let published = try await engine.publish(sampleReport(deviceID: "mac-a"))
    XCTAssertEqual(published.state.devices.count, 1)

    backend.alwaysConflict = true
    do {
      _ = try await engine.publish(sampleReport(deviceID: "mac-a"))
      XCTFail("Expected conflictExhausted")
    } catch let error as SyncError {
      XCTAssertEqual(error, .conflictExhausted)
    }
  }

  func testEngineSubscribeUsesCurrentAccount() async throws {
    let backend = MockSyncBackend()
    let engine = SyncRecordEngine(backend: backend)

    backend.account = "user-1"
    try await engine.subscribe()
    backend.account = "user-2"
    try await engine.subscribe()
    XCTAssertEqual(backend.subscribedAccounts, ["user-1", "user-2"])
  }

  // MARK: - Simulator Fixture File Store

  func testFixtureFileStoreFetchAndAtomicMarkRead() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let fileURL = tempDir.appendingPathComponent("dashboard.json")
    let store = FixtureFileStore(url: fileURL)

    // Missing file returns empty state.
    let empty = try await store.fetch()
    XCTAssertEqual(empty, SyncState())

    // Publish / write fixture and verify fetch.
    let initial = SyncState(devices: ["mac-a": sampleReport()])
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try SyncCoding.encode(initial, prettyPrinted: true).write(to: fileURL, options: .atomic)
    let fetched = try await store.fetch()
    XCTAssertEqual(fetched, initial)

    // Atomic markRead removes only exact reply ID and persists to disk.
    let updated = try await store.markRead(deviceID: "mac-a", ids: ["Codex/s1/r1"])
    XCTAssertEqual(updated.devices["mac-a"]?.unread, 1)
    let reloaded = try await store.fetch()
    XCTAssertEqual(reloaded, updated)
  }

  // MARK: - ReportMapper, Privacy, DeviceIdentity, DashboardExporter

  func testReportMapperPrivacySanitizationAndOrdering() throws {
    let longTitle = "   Build   " + String(repeating: "x", count: 200)
    let snapshot = Snapshot(
      sessions: [
        Session(provider: .codex, key: "1234567890", title: "  \n ", running: true, markers: []),
        Session(provider: .claude, key: "abcdef1234", title: longTitle, running: false, markers: ["m1"]),
        Session(
          provider: .cloud, key: "c1", title: "Cloud work", running: true, markers: [],
          receiptsUnavailable: true),
      ],
      errors: [.gravity: "No local data"]
    )
    var ledger = Ledger()
    ledger.unread = [
      Reply(session: "Claude/abcdef1234", marker: "m1", since: t0.addingTimeInterval(50)),
      Reply(session: "Codex/1234567890", marker: "m0", since: t0.addingTimeInterval(10)),
    ]
    let usage = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.42, detail: "All cores"),
      memory: UsageReading("RAM", used: 16 * 1_073_741_824, total: 32 * 1_073_741_824),
      disk: UsageReading("SSD", used: 200_000_000_000, total: 500_000_000_000)
    )

    let report = ReportMapper.makeReport(
      deviceID: "dev-1",
      deviceName: "Test Mac",
      snapshot: snapshot,
      ledger: ledger,
      usage: usage,
      includeMini: false,
      now: t0
    )

    XCTAssertEqual(report.id, "dev-1")
    XCTAssertEqual(report.name, "Test Mac")
    XCTAssertEqual(report.metrics.map(\.label), ["CPU", "RAM", "SSD"])
    XCTAssertEqual(report.agents.first(where: { $0.name == "Codex" })?.running, 1)
    XCTAssertEqual(report.agents.first(where: { $0.name == "Codex" })?.unread, 1)
    XCTAssertEqual(report.agents.first(where: { $0.name == "Antigravity" })?.issue, "No local data")
    XCTAssertNil(report.agents.first(where: { $0.name == "Antigravity" })?.unread)
    XCTAssertNil(report.agents.first(where: { $0.name == "Codex · Cloud" })?.unread)
    XCTAssertEqual(report.agents.first(where: { $0.name == "Codex · Cloud" })?.running, 1)
    XCTAssertFalse(report.agents.contains(where: { $0.name == Provider.mini.rawValue }))

    // Newest unread reply sorted first.
    XCTAssertEqual(report.activities.first?.id, "Claude/abcdef1234")
    XCTAssertEqual(report.activities.first?.title.count, ReportMapper.maxTitleLength)
    XCTAssertTrue(report.activities.first?.title.hasSuffix("…") == true)
    XCTAssertEqual(
      report.activities.first?.replies, ["Claude/abcdef1234/m1": t0.addingTimeInterval(50)])

    // Blank title falls back cleanly to "Session <8 chars>".
    let codexActivity = report.activities.first(where: { $0.id == "Codex/1234567890" })
    XCTAssertEqual(codexActivity?.title, "Session 12345678")
    XCTAssertEqual(codexActivity?.running, true)
  }

  func testStableDeviceIdentityAndReadOnlyLookup() {
    let suiteName = "codemon.test.identity.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Non-persisting lookup does not write to UserDefaults.
    _ = DeviceIdentity.id(in: defaults, persist: false)
    XCTAssertNil(defaults.string(forKey: DeviceIdentity.defaultsKey))

    // Persisting lookup creates a stable UUID across calls.
    let first = DeviceIdentity.id(in: defaults, persist: true)
    let second = DeviceIdentity.id(in: defaults, persist: true)
    XCTAssertFalse(first.isEmpty)
    XCTAssertEqual(first, second)
    XCTAssertEqual(DeviceIdentity.id(in: defaults, persist: false), first)
  }

  func testDashboardExporterWritesValidSyncStateWithoutMutatingRealLedger() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let outPath = tempDir.appendingPathComponent("nested/dashboard.json").path

    let originalLedger = Ledger()
    let snapshot = Snapshot(
      sessions: [
        Session(provider: .codex, key: "s1", title: "Ship feature", running: false, markers: ["m1"])
      ],
      errors: [:]
    )
    let exported = try DashboardExporter.export(
      to: outPath,
      snapshot: snapshot,
      baseLedger: originalLedger,
      usage: nil,
      deviceID: "export-mac",
      deviceName: "Export Mac",
      includeMini: false,
      now: t0
    )

    // Caller's ledger was never mutated.
    XCTAssertTrue(originalLedger.unread.isEmpty)
    XCTAssertTrue(originalLedger.seen.isEmpty)

    // Exported file decodes cleanly with standard JSONDecoder as SyncState.
    let data = try Data(contentsOf: URL(fileURLWithPath: outPath))
    let decoded = try JSONDecoder().decode(SyncState.self, from: data)
    XCTAssertEqual(decoded, exported)
    XCTAssertEqual(decoded.devices["export-mac"]?.unread, 1)
    XCTAssertEqual(replyKeys(decoded.devices["export-mac"]), ["Codex/s1/m1"])
  }

  // MARK: - Mac SyncPublisher

  @MainActor
  func testDashboardMachinesFollowSyncAndClearOnAccountChangeOrDisable() async {
    let suite = "codemon.test.machines.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    let studio = sampleReport()
    let mini = sampleReport(deviceID: "mac-b", name: "Mini")
    let reports = Box([studio.id: studio, mini.id: mini])
    let publisher = SyncPublisher(defaults: defaults, isAvailable: true) { local in
      var devices = reports.value
      devices[local.id] = local
      return SyncPublishResult(state: SyncState(devices: devices), acknowledged: [])
    }
    var machines = DashboardMachines()
    publisher.onRemoteReports = { machines.update($0) }
    publisher.update(snapshot: Snapshot(), ledger: Ledger(), usage: nil)
    await publisher.waitForIdle()
    XCTAssertEqual(machines.reports, [mini, studio])
    XCTAssertNil(machines.selected)
    machines.selectedID = studio.id
    XCTAssertEqual(machines.selected, studio)
    let refreshed = sampleReport(updated: t0.addingTimeInterval(60), running: true)
    reports.value[studio.id] = refreshed
    publisher.requestSync()
    await publisher.waitForIdle()
    XCTAssertEqual(machines.selected, refreshed)
    machines.selectedID = nil
    XCTAssertNil(machines.selected)
    machines.selectedID = mini.id
    reports.value[mini.id] = nil
    publisher.requestSync()
    await publisher.waitForIdle()
    XCTAssertNil(machines.selectedID)
    machines.selectedID = studio.id
    publisher.handleAccountChange()
    XCTAssertTrue(machines.reports.isEmpty)
    XCTAssertNil(machines.selectedID)
    await publisher.waitForIdle()
    XCTAssertEqual(machines.reports, [refreshed])
    machines.selectedID = studio.id
    publisher.setEnabled(false)
    XCTAssertTrue(machines.reports.isEmpty)
    XCTAssertNil(machines.selectedID)
  }

  @MainActor
  func testPublisherPublishesChangesASAPAndHeartbeatAt60Seconds() async {
    let suiteName = "codemon.test.pub.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    var currentTime = t0
    let publishedReports = Box<[MacReport]>([])

    let publisher = SyncPublisher(
      defaults: defaults,
      deviceName: "My Mac",
      isAvailable: true,
      heartbeatInterval: 60,
      clock: { currentTime },
      publishHandler: { report in
        publishedReports.modify { $0.append(report) }
        return SyncPublishResult(state: SyncState(devices: [report.id: report]), acknowledged: [])
      }
    )

    let snap1 = Snapshot(
      sessions: [Session(provider: .codex, key: "s1", title: "Task", running: true, markers: [])],
      errors: [:]
    )
    let usage1 = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.2, detail: "All cores"),
      memory: UsageReading("RAM", used: 1, total: 2),
      disk: UsageReading("SSD", used: 1, total: 2)
    )
    let ledger1 = Ledger()

    // Initial update publishes immediately.
    publisher.update(snapshot: snap1, ledger: ledger1, usage: usage1, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(publishedReports.value.count, 1)
    XCTAssertEqual(publisher.status, .synced(t0))

    // 10s later, only CPU changed -> should NOT publish yet.
    currentTime = t0.addingTimeInterval(10)
    let usage2 = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.8, detail: "All cores"),
      memory: UsageReading("RAM", used: 1, total: 2),
      disk: UsageReading("SSD", used: 1, total: 2)
    )
    publisher.update(snapshot: snap1, ledger: ledger1, usage: usage2, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(publishedReports.value.count, 1)

    // 15s later, new unread reply -> publishes ASAP!
    currentTime = t0.addingTimeInterval(15)
    var ledger2 = Ledger()
    ledger2.unread = [Reply(session: "Codex/s1", marker: "r1", since: currentTime)]
    publisher.update(snapshot: snap1, ledger: ledger2, usage: usage2, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(publishedReports.value.count, 2)
    XCTAssertEqual(publishedReports.value.last?.unread, 1)

    // 65s after last publish, unchanged activities -> periodic heartbeat/metrics publishes!
    currentTime = t0.addingTimeInterval(80)
    publisher.update(snapshot: snap1, ledger: ledger2, usage: usage2, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(publishedReports.value.count, 3)
  }

  @MainActor
  func testPublisherSendsAgentLimitChangesAndContextWarningsBeforeHeartbeat() async throws {
    let suiteName = "codemon.test.monitoring.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let published = Box<[MacReport]>([])
    let publisher = SyncPublisher(
      defaults: defaults,
      deviceName: "Test Mac",
      isAvailable: true,
      heartbeatInterval: 3600,
      clock: { self.t0 },
      publishHandler: { report in
        published.modify { $0.append(report) }
        return SyncPublishResult(state: SyncState(devices: [report.id: report]), acknowledged: [])
      }
    )
    var snapshot = Snapshot(sessions: [
      Session(provider: .codex, key: "s1", title: "Build", running: true, markers: [],
        preview: "Private conversation text", contextFraction: 0.84)
    ])
    let limit = AgentLimit(
      id: "primary", provider: "Codex", window: "5-hour", remaining: 20,
      reset: t0.addingTimeInterval(1800), observed: t0, windowDuration: 18_000,
      projectedExhaustion: t0.addingTimeInterval(900)
    )

    publisher.update(snapshot: snapshot, ledger: Ledger(), usage: nil,
      contextWarningThreshold: 85, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(published.value.count, 1)
    XCTAssertTrue(published.value[0].contextWarnings.isEmpty)

    publisher.update(snapshot: snapshot, ledger: Ledger(), usage: nil,
      agentLimits: [limit], contextWarningThreshold: 85, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(published.value.count, 2)
    XCTAssertEqual(published.value.last?.agentLimits, [limit])

    snapshot.sessions[0].contextFraction = 0.85
    publisher.update(snapshot: snapshot, ledger: Ledger(), usage: nil,
      agentLimits: [limit], contextWarningThreshold: 85, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(published.value.count, 3)

    let warningReport = try XCTUnwrap(published.value.last)
    let encoded = try SyncCoding.encode(warningReport)
    XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Private conversation text"))
    let decoded = try SyncCoding.decode(MacReport.self, from: encoded)
    XCTAssertEqual(decoded.contextWarnings.first?.contextWarningPercent, 85)
    XCTAssertEqual(decoded.agentLimits?.first?.projectedExhaustion, limit.projectedExhaustion)

    snapshot.sessions[0].contextFraction = 0.3
    publisher.update(snapshot: snapshot, ledger: Ledger(), usage: nil,
      agentLimits: [limit], contextWarningThreshold: 85, includeMini: false)
    await publisher.waitForIdle()
    XCTAssertEqual(published.value.count, 4)
    XCTAssertTrue(try XCTUnwrap(published.value.last).contextWarnings.isEmpty)
  }

  @MainActor
  func testPublisherSendsMacInactivityChangesBeforeHeartbeat() async {
    let suiteName = "codemon.test.idle.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let allowed = Box<[Bool?]>([])
    let publisher = SyncPublisher(
      defaults: defaults,
      isAvailable: true,
      heartbeatInterval: 3600,
      clock: { self.t0 },
      publishHandler: { report in
        allowed.modify { $0.append(report.phoneAlertsAllowed) }
        return SyncPublishResult(state: SyncState(devices: [report.id: report]), acknowledged: [])
      }
    )

    for status in [false, true, true, false] {
      publisher.update(snapshot: Snapshot(), ledger: Ledger(), usage: nil,
        phoneAlertsAllowed: status, includeMini: false)
      await publisher.waitForIdle()
    }
    XCTAssertEqual(allowed.value, [false, true, false])
  }

  @MainActor
  func testPublisherAppliesRemoteAcknowledgmentsToLedgerWithoutLooping() async {
    let suiteName = "codemon.test.ack.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let snap = Snapshot(
      sessions: [
        Session(provider: .codex, key: "s1", title: "Task", running: false, markers: ["r1", "r2"])
      ],
      errors: [:]
    )
    var ledger = Ledger()
    _ = ledger.update(snap, at: t0)
    XCTAssertEqual(ledger.unread.map(\.id), ["Codex/s1/r1", "Codex/s1/r2"])

    let publishCount = Box(0)
    let publisher = SyncPublisher(
      defaults: defaults,
      deviceName: "My Mac",
      isAvailable: true,
      clock: { self.t0 },
      publishHandler: { report in
        publishCount.modify { $0 += 1 }
        let serverState = SyncState(devices: [report.id: report])
          .applyingReads(deviceID: report.id, ids: ["Codex/s1/r1"])
        return SyncPublishResult(state: serverState, acknowledged: ["Codex/s1/r1"])
      }
    )

    publisher.onAcknowledge = { ids in
      ledger.unread.removeAll { ids.contains($0.id) }
      // Feed post-ack ledger right back into publisher like Monitor.save does.
      publisher.update(snapshot: snap, ledger: ledger, usage: nil, includeMini: false)
    }

    publisher.update(snapshot: snap, ledger: ledger, usage: nil, includeMini: false)
    await publisher.waitForIdle()

    // Exact reply r1 removed, r2 preserved, seen preserved, and no redundant second publish.
    XCTAssertEqual(ledger.unread.map(\.id), ["Codex/s1/r2"])
    XCTAssertEqual(ledger.seen["Codex/s1"], ["r1", "r2"])
    XCTAssertEqual(publishCount.value, 1)
  }

  @MainActor
  func testPublisherOfflineRetryAndAccountSwitchAndAdHocSafety() async {
    let suiteName = "codemon.test.retry.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.set(true, forKey: SyncPublisher.enabledKey)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Ad hoc safety: unavailable build never calls publishHandler.
    let adHocCalled = Box(false)
    let adHocPublisher = SyncPublisher(
      defaults: defaults,
      deviceName: "AdHoc",
      isAvailable: false,
      publishHandler: { report in
        adHocCalled.value = true
        return SyncPublishResult(state: SyncState(devices: [report.id: report]), acknowledged: [])
      }
    )
    adHocPublisher.update(snapshot: Snapshot(), ledger: Ledger(), usage: nil, includeMini: false)
    await adHocPublisher.waitForIdle()
    XCTAssertFalse(adHocCalled.value)
    XCTAssertEqual(adHocPublisher.status, .unavailable)

    // Offline failure retries automatically after backoff and succeeds.
    let attempts = Box(0)
    let syncedExpectation = expectation(description: "Recovered after offline retry")
    let publisher = SyncPublisher(
      defaults: defaults,
      deviceName: "My Mac",
      isAvailable: true,
      backoffBase: 0.05,
      publishHandler: { report in
        let count = attempts.modify { value -> Int in
          value += 1
          return value
        }
        if count == 1 { throw SyncError.offline }
        return SyncPublishResult(state: SyncState(devices: [report.id: report]), acknowledged: [])
      }
    )
    var fulfilled = false
    publisher.onStatusChange = { status in
      if !fulfilled, case .synced = status {
        fulfilled = true
        syncedExpectation.fulfill()
      }
    }

    publisher.update(snapshot: Snapshot(), ledger: Ledger(), usage: nil, includeMini: false)
    await fulfillment(of: [syncedExpectation], timeout: 2.0)
    publisher.onStatusChange = nil
    XCTAssertEqual(attempts.value, 2)

    // Account switch resets digest and triggers fresh publish.
    let beforeSwitch = attempts.value
    publisher.handleAccountChange()
    await publisher.waitForIdle()
    XCTAssertEqual(attempts.value, beforeSwitch + 1)

    // Toggle off stops publishing and sets status .off.
    publisher.setEnabled(false)
    XCTAssertEqual(publisher.status, .off)
    let beforeOffUpdate = attempts.value
    publisher.update(
      snapshot: Snapshot(sessions: [
        Session(provider: .codex, key: "x", title: "New", running: true, markers: [])
      ]),
      ledger: Ledger(),
      usage: nil,
      includeMini: false
    )
    await publisher.waitForIdle()
    XCTAssertEqual(attempts.value, beforeOffUpdate)
  }
}

// MARK: - Mock CloudKit Record Backend

private final class MockSyncBackend: SyncRecordBackend {
  private final class TagBox {
    let version: Int
    init(_ version: Int) { self.version = version }
  }

  var account = "account-1"
  var storedData: Data?
  var version = 0
  var saveCalls = 0
  var conflictCount = 0
  var alwaysConflict = false
  var transientFailuresRemaining = 0
  var subscribedAccounts = [String]()
  var beforeNextSave: ((Data?) throws -> Data)?
  var onFetch: (() -> Void)?

  func accountToken() async throws -> String {
    account
  }

  func fetchRecord() async throws -> SyncStoredRecord? {
    defer { onFetch?() }
    guard let storedData else { return nil }
    return SyncStoredRecord(data: storedData, token: TagBox(version))
  }

  func saveRecord(_ record: SyncStoredRecord) async throws -> SyncStoredRecord {
    saveCalls += 1
    if transientFailuresRemaining > 0 {
      transientFailuresRemaining -= 1
      throw SyncBackendFailure.retryable(after: 0.05, underlying: .offline)
    }
    if let interceptor = beforeNextSave {
      beforeNextSave = nil
      storedData = try interceptor(storedData)
      version += 1
    }
    if alwaysConflict {
      conflictCount += 1
      throw SyncBackendFailure.conflict(
        serverRecord: SyncStoredRecord(data: storedData, token: TagBox(version)))
    }
    let expectedVersion = (record.token as? TagBox)?.version ?? 0
    if expectedVersion != version {
      conflictCount += 1
      throw SyncBackendFailure.conflict(
        serverRecord: SyncStoredRecord(data: storedData, token: TagBox(version)))
    }
    storedData = record.data
    version += 1
    return SyncStoredRecord(data: storedData, token: TagBox(version))
  }

  func subscribe(accountToken: String) async throws {
    subscribedAccounts.append(accountToken)
  }
}

extension SyncTests {
  func testChatRoutesUseExactThreadAndUniqueMac() {
    let key = UUID().uuidString
    func row(_ agent: String) -> Activity {
      Activity(id: agent + "/" + key, agent: agent, title: "Shared title", running: true, replies: [:])
    }
    let remote = row("Codex · Mac mini")
    let local = row("Codex")
    var monitor = sampleReport()
    monitor.activities = [remote, row("Claude"), row("Codex · Cloud")]
    var owner = sampleReport(deviceID: "owner", updated: Date())
    owner.activities = [local]
    var state = SyncState()
    state.devices[owner.id] = owner
    XCTAssertTrue(state.chatTargets(for: monitor).isEmpty)
    owner.quickReplyEnabled = true
    state.devices[owner.id] = owner
    XCTAssertEqual(state.chatTargets(for: owner)[local.id]?.deviceID, owner.id)
    let targets = state.chatTargets(for: monitor)
    XCTAssertEqual(targets.count, 1)
    XCTAssertEqual(targets[remote.id]?.activity, local)
    XCTAssertEqual(targets[remote.id]?.deviceID, owner.id)
    var other = sampleReport(deviceID: "other", updated: Date())
    other.activities = [local]
    other.quickReplyEnabled = true
    state.devices[other.id] = other
    XCTAssertTrue(state.chatTargets(for: monitor).isEmpty)
    state.devices[owner.id] = nil
    other.activities = [Activity(id: "Codex/" + UUID().uuidString, agent: "Codex",
      title: local.title, running: true, replies: [:])]
    state.devices[other.id] = other
    XCTAssertTrue(state.chatTargets(for: monitor).isEmpty)
  }
}
