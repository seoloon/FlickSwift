import Foundation
import FlickCore
import Security

/// Where secrets live. Production uses the Keychain; tests inject memory.
public protocol SecretsBackend: Sendable {
    func set(_ secret: String, key: String) throws
    func get(key: String) throws -> String?
    func remove(key: String) throws
}

/// In-memory backend for tests.
public final class MemoryBackend: SecretsBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init() {}

    public func set(_ secret: String, key: String) throws {
        lock.withLock { values[key] = secret }
    }

    public func get(key: String) throws -> String? {
        lock.withLock { values[key] }
    }

    public func remove(key: String) throws {
        lock.withLock { values[key] = nil }
    }
}

/// `kSecClassGenericPassword` items, service `com.seoloon.flick`, readable
/// after the first unlock. On macOS the data protection keychain is used (no
/// per-app prompts); there is deliberately no plaintext fallback.
public struct KeychainBackend: SecretsBackend {
    public static let service = "com.seoloon.flick"

    public init() {}

    private func query(_ key: String) -> [CFString: Any] {
        var q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: key,
        ]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain] = true
        #endif
        return q
    }

    private func unavailable(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoCredentialStore.tag("The system credential store is not available (status \(status)). Unlock it or allow Flick to use it, then try again."))
    }

    public func set(_ secret: String, key: String) throws {
        let data = Data(secret.utf8)
        let update = SecItemUpdate(query(key) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw saveError(update) }
        var add = query(key)
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw saveError(status) }
    }

    private func saveError(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoSecretSave.tag("Flick could not save a credential in the system store (status \(status)). Unlock it and try again."))
    }

    public func get(key: String) throws -> String? {
        var q = query(key)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw unavailable(status) }
        guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
            throw FlickError.storage(FlickCode.stoVaultUnreadable.tag("The saved credentials cannot be read back. Sign in to your servers again."))
        }
        return text
    }

    public func remove(key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw unavailable(status) }
    }
}

/// Tokens in the credential store. Nothing secret touches disk.
public enum Secrets {
    public static func store(_ secret: String, key: String, in backend: any SecretsBackend = KeychainBackend()) throws {
        try backend.set(secret, key: key)
    }

    /// `nil` when nothing is stored under `key`.
    public static func load(key: String, in backend: any SecretsBackend = KeychainBackend()) throws -> String? {
        try backend.get(key: key)
    }

    public static func delete(key: String, in backend: any SecretsBackend = KeychainBackend()) throws {
        try backend.remove(key: key)
    }

    private static func serverKey(_ id: ServerID) -> String { "server:\(id)" }

    public static func storeToken(_ token: String, for server: ServerID, in backend: any SecretsBackend = KeychainBackend()) throws {
        try store(token, key: serverKey(server), in: backend)
    }

    public static func loadToken(for server: ServerID, in backend: any SecretsBackend = KeychainBackend()) throws -> String? {
        try load(key: serverKey(server), in: backend)
    }

    public static func deleteToken(for server: ServerID, in backend: any SecretsBackend = KeychainBackend()) throws {
        try delete(key: serverKey(server), in: backend)
    }
}
