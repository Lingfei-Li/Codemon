import Foundation

#if DEBUG
  #if CLOUDKIT_BUILD
    import CloudKit
  #endif

  enum LiveRoundTripSupport {
    struct SyntheticSpec: Codable, Equatable {
      let deviceID: String
      let deviceName: String
      let activityID: String
      let replyID: String
      let title: String

      static func makeUnique(runTag: String? = nil) -> SyntheticSpec {
        let token =
          runTag?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
          ? runTag!.trimmingCharacters(in: .whitespacesAndNewlines)
          : String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        return SyntheticSpec(
          deviceID: "codemon-live-probe-\(token)",
          deviceName: "Codemon Probe \(token.prefix(4).uppercased())",
          activityID: "Codex/live-probe-\(token)",
          replyID: "live-probe-reply-\(token)",
          title: "Live CloudKit Round-Trip (\(token.prefix(4).uppercased()))"
        )
      }

      func makeReport(now: Date = Date()) -> MacReport {
        MacReport(
          id: deviceID,
          name: deviceName,
          updated: now,
          metrics: [
            Metric(label: "CPU", fraction: 0.24, detail: "24%"),
            Metric(label: "RAM", fraction: 0.48, detail: "15.4 / 32 GB"),
            Metric(label: "SSD", fraction: 0.52, detail: "260 / 500 GB"),
          ],
          agents: [
            AgentCount(name: "Codex", running: 1, unread: 1, issue: nil)
          ],
          activities: [
            Activity(
              id: activityID,
              agent: "Codex",
              title: title,
              running: true,
              replies: [replyID: now]
            )
          ]
        )
      }
    }

    struct CleanupResult: Codable, Equatable {
      let recordExisted: Bool
      let removedDevice: Bool
      let removedAcks: Bool
      let remainingDeviceCount: Int
      let remainingAckDeviceCount: Int
    }

    #if CLOUDKIT_BUILD
      struct AccountProbeStatus: Codable, Equatable {
        let containerIdentifier: String
        let accountStatus: String
        let userRecordNamePrefix: String?
        let existingDeviceCount: Int
        let existingDeviceIDs: [String]
      }

      static func probeAccountAndState() async throws -> AccountProbeStatus {
        let container = CKContainer(identifier: SyncStore.containerIdentifier)
        let status = try await container.accountStatus()
        let statusName: String
        switch status {
        case .available: statusName = "available"
        case .noAccount: statusName = "noAccount"
        case .restricted: statusName = "restricted"
        case .couldNotDetermine: statusName = "couldNotDetermine"
        case .temporarilyUnavailable: statusName = "temporarilyUnavailable"
        @unknown default: statusName = "unknown"
        }

        var userPrefix: String?
        if status == .available || status == .temporarilyUnavailable {
          if let userID = try? await container.userRecordID() {
            userPrefix = String(userID.recordName.prefix(8))
          }
        }

        let state = try await SyncStore.fetch()
        let ids = state.devices.keys.sorted()
        return AccountProbeStatus(
          containerIdentifier: SyncStore.containerIdentifier,
          accountStatus: statusName,
          userRecordNamePrefix: userPrefix,
          existingDeviceCount: ids.count,
          existingDeviceIDs: ids
        )
      }

      static func removeSyntheticDevice(
        deviceID: String,
        maxAttempts: Int = 6
      ) async throws -> CleanupResult {
        let container = CKContainer(identifier: SyncStore.containerIdentifier)
        let status = try await container.accountStatus()
        switch status {
        case .available, .temporarilyUnavailable:
          _ = try await container.userRecordID()
        case .noAccount:
          throw SyncError.noAccount
        case .restricted:
          throw SyncError.restricted
        case .couldNotDetermine:
          throw SyncError.temporarilyUnavailable
        @unknown default:
          throw SyncError.temporarilyUnavailable
        }

        let database = container.privateCloudDatabase
        let recordID = CKRecord.ID(recordName: SyncStore.recordName)

        var record: CKRecord?
        do {
          record = try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
          return CleanupResult(
            recordExisted: false,
            removedDevice: false,
            removedAcks: false,
            remainingDeviceCount: 0,
            remainingAckDeviceCount: 0
          )
        }

        for attempt in 0..<max(1, maxAttempts) {
          guard let currentRecord = record else {
            return CleanupResult(
              recordExisted: false,
              removedDevice: false,
              removedAcks: false,
              remainingDeviceCount: 0,
              remainingAckDeviceCount: 0
            )
          }

          let rawData = currentRecord[SyncStore.payloadKey] as? Data
          var payload: SyncPayload
          if let rawData, !rawData.isEmpty {
            payload = try SyncCoding.decode(SyncPayload.self, from: rawData)
          } else {
            payload = SyncPayload()
          }

          let hadDevice = payload.devices.removeValue(forKey: deviceID) != nil
          let hadAcks = payload.acknowledged.removeValue(forKey: deviceID) != nil
          let result = CleanupResult(
            recordExisted: true,
            removedDevice: hadDevice,
            removedAcks: hadAcks,
            remainingDeviceCount: payload.devices.count,
            remainingAckDeviceCount: payload.acknowledged.count
          )

          guard hadDevice || hadAcks else {
            return result
          }

          currentRecord[SyncStore.payloadKey] = try SyncCoding.encode(payload) as CKRecordValue
          do {
            _ = try await database.save(currentRecord)
            return result
          } catch let error as CKError where error.code == .serverRecordChanged {
            if let serverRecord = error.serverRecord {
              record = serverRecord
            } else {
              record = try await database.record(for: recordID)
            }
          } catch let error as CKError
            where [.zoneBusy, .serviceUnavailable, .requestRateLimited].contains(error.code)
          {
            guard attempt + 1 < maxAttempts else { throw error }
            let delay = max(0.05, min(error.retryAfterSeconds ?? 0.5, 2.0))
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            record = try await database.record(for: recordID)
          }
        }
        throw SyncError.conflictExhausted
      }
    #endif
  }
#endif
