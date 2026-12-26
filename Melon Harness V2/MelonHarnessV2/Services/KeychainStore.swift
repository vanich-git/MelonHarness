import Foundation
import Security

/// Small wrapper over the login Keychain for the account refresh token:
/// `account.json` keeps a copy for compatibility, the Keychain is the
/// primary store and survives file copies and backups.
enum KeychainStore {
    static let accountService = "su.melon.harness.v2.account"

    @discardableResult
    static func set(_ value: String?, account: String, service: String = accountService) -> Bool {
        remove(account: account, service: service)
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else { return true }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func get(account: String, service: String = accountService) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            // Never block a launch on a Keychain access dialog (ad-hoc builds
            // change code identity); callers fall back to the 0600 JSON file.
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(account: String, service: String = accountService) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
