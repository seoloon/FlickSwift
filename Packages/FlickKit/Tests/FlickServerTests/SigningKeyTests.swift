import CryptoKit
import Foundation
import Testing
@testable import FlickServer

// Port of DESK `crates/flickserver/src/key.rs` tests.
@Suite struct SigningKeyTests {
    private func key() throws -> SigningKey {
        try SigningKey.parse("main:my-flick:0123456789abcdef0123456789abcdef")
    }

    private func object(_ part: Substring) throws -> [String: Any] {
        let data = try #require(base64URLDecode(part))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func keyParsingRequiresAllPartsAndARealSecret() throws {
        #expect(throws: KeyError()) { try SigningKey.parse("main:my-flick") }
        #expect(throws: KeyError()) { try SigningKey.parse("main:my-flick:short") }
        #expect(throws: KeyError(), "space in the kid") { try SigningKey.parse("ma in:my-flick:0123456789abcdef0123456789abcdef") }
        let k = try SigningKey.parse("main:srv:secret:with:colons:0123456789abcdef0123456789")
        #expect(k.serverID == "srv")
        #expect(!String(reflecting: k).contains("0123456789"), "the secret must not be printable")
        var dumped = ""
        dump(k, to: &dumped)
        #expect(!dumped.contains("0123456789") && dumped.contains("srv"), "nor visible through reflection")
    }

    @Test func mintedTokenHasTheClaimsFlickSyncRequires() throws {
        let who = Identity(userID: "alice", displayName: "Alice")
        let t = Token.mint(key: try key(), who: who, ttl: 3600, now: 1_790_000_000)
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        try #require(parts.count == 3)
        let header = try object(parts[0])
        let claims = try object(parts[1])
        #expect(header["alg"] as? String == "HS256")
        #expect(header["kid"] as? String == "main")
        #expect(claims["sub"] as? String == "alice")
        #expect(claims["server_id"] as? String == "my-flick")
        #expect(claims["aud"] as? String == "flicksync")
        #expect(claims["exp"] as? Int == 1_790_003_600)
        #expect((claims["perms"] as? [String])?.contains("rooms:create") == true)
        // Sorted keys, as `serde_json` writes them.
        #expect(base64URLDecode(parts[0]).map { String(decoding: $0, as: UTF8.self) } == #"{"alg":"HS256","kid":"main","typ":"JWT"}"#)
    }

    @Test func signatureIsStandardHMACSHA256() throws {
        // RFC 7515-style check: recompute independently.
        let who = Identity(userID: "bob", displayName: "Bob")
        let t = Token.mint(key: try key(), who: who, ttl: 60, now: 1)
        let dot = try #require(t.lastIndex(of: "."))
        let input = t[..<dot]
        let mac = HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: SymmetricKey(data: Data("0123456789abcdef0123456789abcdef".utf8)))
        #expect(t[t.index(after: dot)...] == base64URL(Data(mac)))
    }

    @Test func userIDsAreSanitized() {
        #expect(Token.sanitizeUserID("a b/c<d>") == "abcd")
        #expect(Token.sanitizeUserID("///") == "flick")
        #expect(Token.sanitizeUserID(String(repeating: "x", count: 300)).count == 128)
    }
}
