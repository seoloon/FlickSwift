import Foundation
import Testing
import FlickCore
@testable import FlickStorage

@Suite struct SecretsTests {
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
