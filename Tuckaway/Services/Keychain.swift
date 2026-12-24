import Foundation
import Security

/// Stores one secret string per account in the login keychain.
enum Keychain {
    /// The bundle id, so test builds never touch the real key.
    private static let service = Bundle.main.bundleIdentifier ?? "com.kawish.Tuckaway"

    static func read(_ account: String) -> String {
        let done = Trace.begin() // can block on a macOS password prompt
        defer { done("") }
        var query = base(account)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ value: String, for account: String) {
        let done = Trace.begin() // can block on a macOS password prompt
        defer { done("") }
        SecItemDelete(base(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base(account)
        item[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
