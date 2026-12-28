import Foundation

struct RecapNotice: Codable, Equatable {
  let month: String
  let created: Date
  let id: UUID

  func shouldNotify(lastID: String?, now: Date) -> Bool {
    let age = now.timeIntervalSince(created)
    return lastID != id.uuidString && age >= -60 && age < 7 * 86400
  }
}
