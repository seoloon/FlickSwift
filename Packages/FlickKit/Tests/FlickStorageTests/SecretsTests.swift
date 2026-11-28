import Foundation
import Security
import Testing
import FlickCore
@testable import FlickStorage

/// Two fake keychains: the data protection one (needs the entitlement) and the legacy one.
final class FakeKeychain: KeychainAPI, @unchecked Sendable {
    private let lock = NSLock()
    var entitled: Bool
    var dataProtection: [String: Data] = [:]
    var legacy: [String: Data] = [:]
    /// A sandboxed, entitled app on recent macOS: a query without the data
    /// protection flag reaches the data protection keychain too (the logs
    /// show every call going to `SecItem…_ios`).
    var unified = false

    init(entitled: Bool, unified: Bool = false) {
        self.entitled = entitled
        self.unified = unified
    }

    private func routed(_ dp: Bool) -> Bool { dp || (unified && entitled) }

    func set(_ data: Data, key: String, dataProtection dp: Bool) -> OSStatus {
        let dp = routed(dp)
        return lock.withLock {
            if dp {
                guard entitled else { return errSecMissingEntitlement }
                dataProtection[key] = data
            } else { legacy[key] = data }
            return errSecSuccess
        }
    }

    func get(key: String, dataProtection dp: Bool) -> (status: OSStatus, data: Data?) {
        let dp = routed(dp)
        return lock.withLock {
            // Unentitled, the data protection keychain just finds nothing.
            let found = dp ? (entitled ? dataProtection[key] : nil) : legacy[key]
            return found.map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
        }
    }

    func delete(key: String, dataProtection dp: Bool) -> OSStatus {
        let dp = routed(dp)
        return lock.withLock {
            if dp {
                guard entitled else { return errSecMissingEntitlement }
                return dataProtection.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
            }
            return legacy.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
        }
    }
}

@Suite struct SecretsTests {
    #if os(macOS)
    @Test func unsignedBuildFallsBackToLegacyKeychain() throws {
        let fake = FakeKeychain(entitled: false)
        let backend = KeychainBackend(api: fake)
        try backend.set("t1", key: "k")
        #expect(fake.legacy["k"] != nil && fake.dataProtection.isEmpty)
        #expect(try backend.get(key: "k") == "t1")
        try backend.remove(key: "k")
        #expect(try backend.get(key: "k") == nil)
    }

    @Test func deleteThenEntitledBuildDoesNotResurrectLegacyToken() throws {
        let fake = FakeKeychain(entitled: false)
        let backend = KeychainBackend(api: fake)
        try backend.set("old", key: "k")          // unsigned build: legacy
        fake.entitled = true                      // later, an entitled build
        try backend.set("new", key: "k")
        #expect(fake.legacy["k"] == nil, "the stale legacy copy goes with the save")
        #expect(try backend.get(key: "k") == "new")
        try backend.remove(key: "k")
        #expect(try backend.get(key: "k") == nil)
        #expect(fake.legacy.isEmpty && fake.dataProtection.isEmpty)
    }

    /// TestFlight 1.0 (3) on macOS: the token was written, then the clean-up
    /// of the "legacy" copy, which reached the same keychain, deleted it.
    @Test func aSaveSurvivesWhenBothKeychainsAreOne() throws {
        let fake = FakeKeychain(entitled: true, unified: true)
        let backend = KeychainBackend(api: fake)
        try backend.set("t1", key: "k")
        #expect(try backend.get(key: "k") == "t1")
        try backend.set("t2", key: "k")
        #expect(try backend.get(key: "k") == "t2")
        try backend.remove(key: "k")
        #expect(try backend.get(key: "k") == nil)
    }

    @Test func removeClearsBothKeychains() throws {
        let fake = FakeKeychain(entitled: true)
        fake.dataProtection["k"] = Data("a".utf8)
        fake.legacy["k"] = Data("stale".utf8)
        try KeychainBackend(api: fake).remove(key: "k")
        #expect(try KeychainBackend(api: fake).get(key: "k") == nil)
        #expect(fake.legacy.isEmpty)
    }

    #endif

    @Test func secretsRoundtripAndDelete() throws {
        let backend = MemoryBackend()
        try Secrets.store("s3cret", key: "k", in: backend)
        #expect(try Secrets.load(key: "k", in: backend) == "s3cret")
        try Secrets.store("other", key: "k", in: backend)
        #expect(try Secrets.load(key: "k", in: backend) == "other")
        try Secrets.delete(key: "k", in: backend)
        #expect(try Secrets.load(key: "k", in: backend) == nil)
        try Secrets.delete(key: "k", in: backend)

        let id = ServerID()
        try Secrets.storeToken("tok", for: id, in: backend)
        #expect(try Secrets.loadToken(for: id, in: backend) == "tok")
        #expect(try Secrets.load(key: "server:\(id)", in: backend) == "tok")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_KEYCHAIN_TESTS"] != nil))
    func keychainBackendRoundtrip() throws {
        let backend = KeychainBackend()
        let id = ServerID()
        try Secrets.storeToken("secret-token", for: id, in: backend)
        #expect(try Secrets.loadToken(for: id, in: backend) == "secret-token")
        try Secrets.storeToken("rotated", for: id, in: backend)
        #expect(try Secrets.loadToken(for: id, in: backend) == "rotated")
        try Secrets.deleteToken(for: id, in: backend)
        #expect(try Secrets.loadToken(for: id, in: backend) == nil)
    }
}
