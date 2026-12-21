#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

struct CodemonActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    let deviceName: String
    let running: Int
    let unread: Int
    let updated: Date
  }
}
#endif
