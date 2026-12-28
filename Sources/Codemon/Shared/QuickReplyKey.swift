import Foundation
import Security
import CryptoKit

/// A separate, device-local secret for each paired Mac. Never sync the key via iCloud.
enum QuickReplyKey {
  enum Failure: LocalizedError {
    case invalid, keychain
    var errorDescription: String? {
      switch self {
      case .invalid: return "Paste the full pairing key copied from your Mac."
      case .keychain: return "Couldn’t access the Chat key in Keychain."
      }
    }
  }

  static func generate() -> String {
    SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
  }

  private static func query(_ deviceID: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "io.codemon.quick-reply.v1",
     kSecAttrAccount as String: deviceID]
  }

  static func load(deviceID: String) -> String? {
    var attributes = query(deviceID)
    attributes[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data, data.count == 32 else { return nil }
    return data.base64EncodedString()
  }

  static func save(_ key: String, deviceID: String) throws {
    guard let data = Data(base64Encoded: key), data.count == 32 else { throw Failure.invalid }
    let attributes = query(deviceID)
    var values: [String: Any] = [kSecValueData as String: data]
    #if os(iOS)
    values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    var status = SecItemUpdate(attributes as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      values.merge(attributes) { _, new in new }
      status = SecItemAdd(values as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Failure.keychain }
  }

  static func remove(deviceID: String) throws {
    let status = SecItemDelete(query(deviceID) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain }
  }
}
