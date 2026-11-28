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

/// The raw keychain calls, one keychain at a time, so the fallback logic can
/// be tested without touching the real one. `dataProtection` selects the data
/// protection keychain (always the case off macOS).
public protocol KeychainAPI: Sendable {
    func set(_ data: Data, key: String, dataProtection: Bool) -> OSStatus
    func get(key: String, dataProtection: Bool) -> (status: OSStatus, data: Data?)
    func delete(key: String, dataProtection: Bool) -> OSStatus
}

/// The system Security framework.
public struct SystemKeychain: KeychainAPI {
    public init() {}

    private func query(_ key: String, dataProtection: Bool) -> [CFString: Any] {
        var q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: KeychainBackend.service,
            kSecAttrAccount: key,
        ]
        #if os(macOS)
        if dataProtection { q[kSecUseDataProtectionKeychain] = true }
        #endif
        return q
    }

    public func set(_ data: Data, key: String, dataProtection: Bool) -> OSStatus {
        let q = query(key, dataProtection: dataProtection)
        let update = SecItemUpdate(q as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard update == errSecItemNotFound else { return update }
        var add = q
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil)
    }

    public func get(key: String, dataProtection: Bool) -> (status: OSStatus, data: Data?) {
        var q = query(key, dataProtection: dataProtection)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        return (status, result as? Data)
    }

    public func delete(key: String, dataProtection: Bool) -> OSStatus {
        SecItemDelete(query(key, dataProtection: dataProtection) as CFDictionary)
    }
}

/// `kSecClassGenericPassword` items, service `com.seoloon.flick`, readable
/// after the first unlock. On macOS the data protection keychain is used (no
/// per-app prompts). Unsigned or ad hoc signed macOS builds have no
/// keychain-access-groups entitlement, so it answers -34018 (or finds
/// nothing): those use the legacy file keychain instead. The two copies are
/// kept in sync: a save removes the copy in the other keychain, a delete
/// removes both, so a stale token never comes back. There is deliberately no
/// plaintext fallback.
public struct KeychainBackend: SecretsBackend {
    public static let service = "com.seoloon.flick"
    private let api: any KeychainAPI

    public init(api: any KeychainAPI = SystemKeychain()) {
        self.api = api
    }

    private func unavailable(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoCredentialStore.tag("The system credential store is not available (status \(status)). Unlock it or allow Flick to use it, then try again."))
    }

    private func saveError(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoSecretSave.tag("Flick could not save a credential in the system store (status \(status)). Unlock it and try again."))
    }

    public func set(_ secret: String, key: String) throws {
        let data = Data(secret.utf8)
        #if os(macOS)
        // An older copy in the legacy keychain must not outlive this one, so
        // it goes first: in a sandboxed, entitled app a query without the
        // data protection flag reaches the data protection keychain too, and
        // deleting after the save erased the token just saved (TestFlight
        // 1.0 (3): "Sign in again" after every relaunch).
        _ = api.delete(key: key, dataProtection: false)
        #endif
        var status = api.set(data, key: key, dataProtection: true)
        #if os(macOS)
        if status == errSecMissingEntitlement {
            status = api.set(data, key: key, dataProtection: false)
        }
        #endif
        guard status == errSecSuccess else { throw saveError(status) }
    }

    public func get(key: String) throws -> String? {
        var (status, data) = api.get(key: key, dataProtection: true)
        #if os(macOS)
        if status == errSecMissingEntitlement || status == errSecItemNotFound {
            (status, data) = api.get(key: key, dataProtection: false)
        }
        #endif
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw unavailable(status) }
        guard let data, let text = String(data: data, encoding: .utf8) else {
            throw FlickError.storage(FlickCode.stoVaultUnreadable.tag("The saved credentials cannot be read back. Sign in to your servers again."))
        }
        return text
    }

    public func remove(key: String) throws {
        var statuses = [api.delete(key: key, dataProtection: true)]
        #if os(macOS)
        // The item may sit in either keychain (or both): delete from each.
        // The data protection one answers -34018 when it cannot hold items.
        if statuses[0] == errSecMissingEntitlement { statuses[0] = errSecItemNotFound }
        statuses.append(api.delete(key: key, dataProtection: false))
        #endif
        if let bad = statuses.first(where: { $0 != errSecSuccess && $0 != errSecItemNotFound }) {
            throw unavailable(bad)
        }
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
