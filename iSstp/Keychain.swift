//
//  Keychain.swift
//  iSstp
//

import Foundation
import Security

/// Stores account passwords as generic passwords in the login keychain.
enum Keychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "org.axot.iSstp") + ".account"

    struct Error: Swift.Error, CustomStringConvertible {
        let status: OSStatus
        var description: String {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "Keychain error \(status): \(message)"
        }
    }

    private static func query(for id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
    }

    static func password(for id: String) -> String? {
        var q = query(for: id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func setPassword(_ password: String, for id: String, label: String) throws {
        let data = Data(password.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: "iSstp: \(label)",
        ]

        var status = SecItemUpdate(query(for: id) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(for: id)
            add.merge(attributes) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Error(status: status) }
    }

    static func deletePassword(for id: String) {
        SecItemDelete(query(for: id) as CFDictionary)
    }
}
