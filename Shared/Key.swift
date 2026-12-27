import Foundation
import Security

enum Key {
  private static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier!,
      kSecAttrAccount as String: "peer",
    ]
  }
  static func read() -> String? {
    var q = query
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let bytes = result as? Data
    else { return nil }
    return String(data: bytes, encoding: .utf8)
  }
  static func save(_ value: String) throws {
    guard value.count >= 32 else { throw Problem("copy the entire pairing key.") }
    var fields: [String: Any] = [
      kSecValueData as String: Data(value.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
    if status == errSecItemNotFound {
      fields.merge(query) { _, b in b }
      status = SecItemAdd(fields as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Problem("keychain error \(status).") }
  }
}
