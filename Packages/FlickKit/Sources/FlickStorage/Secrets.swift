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

    /// Which keychain a query targets. Unsigned or ad hoc signed macOS builds
    /// have no keychain-access-groups entitlement, so the data protection
    /// keychain answers -34018: those fall back to the legacy file keychain.
    private func query(_ key: String, dataProtection: Bool) -> [CFString: Any] {
        var q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: key,
        ]
        #if os(macOS)
        if dataProtection { q[kSecUseDataProtectionKeychain] = true }
        #endif
        return q
    }

    /// Runs `operation` against the preferred keychain, and on macOS again
    /// against the legacy one when the first reports a missing entitlement (or,
    /// for reads and deletes, finds nothing: an unsigned build keeps its items
    /// in the legacy keychain, where the data protection one cannot see them).
    private func run<R>(_ key: String, alsoWhenAbsent: Bool = false, _ operation: (_ query: [CFString: Any]) -> (status: OSStatus, result: R)) -> (status: OSStatus, result: R) {
        let first = operation(query(key, dataProtection: true))
        #if os(macOS)
        if first.status == errSecMissingEntitlement || (alsoWhenAbsent && first.status == errSecItemNotFound) { return operation(query(key, dataProtection: false)) }
        #endif
        return first
    }

    private func unavailable(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoCredentialStore.tag("The system credential store is not available (status \(status)). Unlock it or allow Flick to use it, then try again."))
    }

    private func saveError(_ status: OSStatus) -> FlickError {
        .storage(FlickCode.stoSecretSave.tag("Flick could not save a credential in the system store (status \(status)). Unlock it and try again."))
    }

    public func set(_ secret: String, key: String) throws {
        let data = Data(secret.utf8)
        let status = run(key) { q -> (OSStatus, Void) in
            let update = SecItemUpdate(q as CFDictionary, [kSecValueData: data] as CFDictionary)
            guard update == errSecItemNotFound else { return (update, ()) }
            var add = q
            add[kSecValueData] = data
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            return (SecItemAdd(add as CFDictionary, nil), ())
        }.status
        guard status == errSecSuccess else { throw saveError(status) }
    }

    public func get(key: String) throws -> String? {
        let (status, found) = run(key, alsoWhenAbsent: true) { q -> (OSStatus, Data?) in
            var q = q
            q[kSecReturnData] = true
            q[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &result)
            return (status, result as? Data)
        }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw unavailable(status) }
        guard let found, let text = String(data: found, encoding: .utf8) else {
            throw FlickError.storage(FlickCode.stoVaultUnreadable.tag("The saved credentials cannot be read back. Sign in to your servers again."))
        }
        return text
    }

    public func remove(key: String) throws {
        let status = run(key, alsoWhenAbsent: true) { q -> (OSStatus, Void) in (SecItemDelete(q as CFDictionary), ()) }.status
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
