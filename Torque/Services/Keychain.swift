import Foundation
import Security

/// Kleiner Schlüsselbund-Zugriff. Einträge bleiben auf diesem Gerät und nur entsperrt lesbar.
enum Keychain {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Der Schlüsselbund ist nicht verfügbar (Fehler \(status))." }
    }

    private nonisolated static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.torque.secrets",
         kSecAttrAccount as String: key]
    }

    nonisolated static func set(_ data: Data, for key: String) throws {
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(key) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(key).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    nonisolated static func get(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    nonisolated static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
