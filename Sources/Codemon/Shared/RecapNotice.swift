import Foundation

struct RecapNotice: Codable, Equatable {
  let month: String
  let created: Date
  let id: UUID

  // Absent on older Macs which only publish an alert.
  var files: [RecapFile]? = nil

  var latestFile: RecapFile? { files?.first { $0.id == id } }

  func shouldNotify(lastID: String?, now: Date) -> Bool {
    let age = now.timeIntervalSince(created)
    return lastID != id.uuidString && age >= -60 && age < 7 * 86400
  }
}

struct RecapFile: Codable, Equatable, Identifiable {
  let id: UUID
  let month: String

  var filename: String { "Codemon-" + (validMonth ? month : id.uuidString) + ".html" }
  var validMonth: Bool {
    month.utf8.count == 7
      && month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil
  }

  func replacingMonth(in files: [Self]) -> [Self] {
    ([self] + files.filter { $0.month != month && $0.id != id }).sorted { $0.month > $1.month }
  }
}

extension RecapNotice {
  var cardTitle: String { RecapFile(id: id, month: month).cardTitle }
}

extension RecapFile {
  var cardTitle: String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM"
    guard let date = formatter.date(from: month) else { return "Monthly recap" }
    formatter.dateFormat = "MMMM yyyy"
    return formatter.string(from: date) + " recap"
  }
}

#if CLOUDKIT_BUILD
  import CloudKit

  enum RecapCloud {
    private static let container = CKContainer(identifier: SyncStore.containerIdentifier)
    private static var database: CKDatabase { container.privateCloudDatabase }

    static func account() async throws -> String {
      try await container.userRecordID().recordName
    }

    private static func key(_ file: RecapFile) -> CKRecord.ID {
      CKRecord.ID(recordName: "recap-" + file.id.uuidString)
    }

    // UUIDs are immutable. A retry after an interrupted save can reuse the same asset.
    static func upload(_ file: RecapFile, from url: URL, accountID: String) async throws {
      guard file.validMonth, try await account() == accountID else { throw SyncError.noAccount }
      let record = CKRecord(recordType: "CodemonRecap", recordID: key(file))
      record["html"] = CKAsset(fileURL: url)
      do {
        _ = try await database.save(record)
      } catch let error as CKError where error.code == .serverRecordChanged {
        guard let existing = try await database.record(for: key(file))["html"] as? CKAsset,
          existing.fileURL != nil
        else { throw error }
      }
      guard try await account() == accountID else { throw SyncError.noAccount }
    }

    static func download(_ file: RecapFile, to url: URL, accountID: String) async throws {
      guard file.validMonth, try await account() == accountID else { throw SyncError.noAccount }
      let record = try await database.record(for: key(file))
      guard let source = (record["html"] as? CKAsset)?.fileURL else {
        throw SyncError.corruptPayload
      }
      let data = try Data(contentsOf: source)
      guard try await account() == accountID else { throw SyncError.noAccount }
      try Task.checkCancellation()
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
    }
  }
#endif
