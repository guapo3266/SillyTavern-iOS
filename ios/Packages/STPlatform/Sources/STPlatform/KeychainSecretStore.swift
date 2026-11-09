import Foundation
import Security

public struct KeychainError: Error, Equatable, Sendable, LocalizedError {
    public var status: OSStatus

    public var errorDescription: String? {
        let detail = SecCopyErrorMessageString(status, nil) as String?
        return "Keychain: \(detail ?? "error \(status)")"
    }
}

/// API keys and other secrets, stored in the iOS Keychain.
///
/// Replaces the plaintext `secrets.json` of the web version. Keys reuse ST's secret
/// identifiers (`api_key_deepseek`, `api_key_custom`, ...; see `SECRET_KEYS` in
/// `src/endpoints/secrets.js`) so importing an existing setup stays a one-to-one mapping.
public struct KeychainSecretStore: Sendable {
    public var service: String

    public init(service: String = "app.stnative.secrets") {
        self.service = service
    }

    /// Returns the stored secret, or `nil` when there is none.
    public func read(_ key: String) throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    /// Stores a secret, replacing any previous value. An empty value deletes it.
    public func write(_ value: String, for key: String) throws {
        guard !value.isEmpty else {
            try delete(key)
            return
        }

        let query = baseQuery(for: key)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            // Readable while the device is locked, so a generation that keeps running
            // in the background can still authenticate; never synced or backed up elsewhere.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            let addStatus = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError(status: addStatus)
            }
        default:
            throw KeychainError(status: updateStatus)
        }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}
