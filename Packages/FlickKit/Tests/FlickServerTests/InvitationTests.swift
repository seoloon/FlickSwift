import Foundation
import Testing
import FlickNet
@testable import FlickServer

// Port of DESK `crates/flickserver/src/invite.rs` tests.

let testKey = "main:default:0123456789abcdef0123456789abcdef0123456789abcdef"
let testLink = "flickserver://sync.example.com/?v=1&tls=1#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg"

@Suite struct InvitationTests {
    private func link(_ authority: String, _ query: String, _ fragment: String) -> String {
        "flickserver://\(authority)\(query)#\(fragment)"
    }

    private func k() -> String {
        "k=\(base64URL(Data(testKey.utf8)))"
    }

    @Test func theServersExampleIsParsedAndReproducedIdentically() throws {
        let inv = try Invitation.parse(testLink)
        #expect(inv.host == "sync.example.com")
        #expect(inv.tls)
        #expect(inv.key.kid == "main")
        #expect(inv.key.serverID == "default")
        #expect(inv.baseURL.absoluteString == "https://sync.example.com/")
        #expect(inv.link == testLink)
    }

    @Test func linksFromBeforeTheRenameAreReadAndWrittenWithTheNewScheme() throws {
        let legacy = testLink.replacingOccurrences(of: "flickserver://", with: "flicksync://")
        let inv = try Invitation.parse(legacy)
        #expect(inv.host == "sync.example.com")
        #expect(inv.link == testLink)
    }

    /// A server without a public URL writes its bind address: no other device can reach it.
    @Test func aLinkToThisMachineIsRecognised() throws {
        let loopback = { (a: String) in try Invitation.parse(self.link(a, "/?v=1&tls=0", self.k())).isLoopback }
        #expect(try loopback("localhost:8080"))
        #expect(try loopback("127.0.0.1:8080"))
        #expect(try loopback("[::1]:8080"))
        #expect(try loopback("0.0.0.0:8080"))
        #expect(try !loopback("192.168.1.20:8080"))
        #expect(try !loopback("sync.example.com"))
        #expect(InvitationInfo(try Invitation.parse(self.link("localhost:8080", "/?v=1&tls=0", self.k()))).loopback)
    }

    @Test func pastedWhitespaceIsTolerated() throws {
        _ = try Invitation.parse("  \n\(testLink)\r\n")
    }

    @Test func anIPv6HostWithAPortOverPlainHTTP() throws {
        let inv = try Invitation.parse(link("[::1]:8443", "/?v=1&tls=0", k()))
        #expect(inv.host == "[::1]:8443")
        #expect(inv.baseURL.absoluteString == "http://[::1]:8443/")
        #expect(!inv.isInsecureRemote, "loopback is local")
    }

    @Test func unknownParametersAreIgnored() throws {
        let inv = try Invitation.parse(link("a.example", "/?v=1&tls=1&futur=x", "\(k())&autre=1"))
        #expect(inv.host == "a.example")
    }

    @Test func theHostIsLowercased() throws {
        #expect(try Invitation.parse(link("Sync.Example.COM", "/?v=1&tls=1", k())).host == "sync.example.com")
    }

    @Test func refusedLinksSayWhy() {
        let ok = { (q: String) in try Invitation.parse(self.link("a.example", q, self.k())) }
        #expect(throws: InviteError.notAnInvitation) { try Invitation.parse("https://a.example") }
        #expect(throws: InviteError.missingKey) { try Invitation.parse("flickserver://a.example/?v=1&tls=1") }
        #expect(throws: InviteError.missingKey) { try Invitation.parse(link("a.example", "/?v=1&tls=1", "other=1")) }
        #expect(throws: InviteError.unsupportedVersion) { try ok("/?v=2&tls=1") }
        #expect(throws: InviteError.badVersion) { try ok("/?tls=1") }
        #expect(throws: InviteError.badTLS) { try ok("/?v=1&tls=2") }
        #expect(throws: InviteError.badTLS) { try ok("/?v=1") }
    }

    @Test func aProxyPrefixIsKeptInTheBaseURLTheAddressAndTheLink() throws {
        let sync = "flickserver://flick.example.com/services/?v=1&tls=1#\(k())"
        let inv = try Invitation.parse(sync)
        #expect(inv.host == "flick.example.com")
        #expect(inv.address == "flick.example.com/services")
        #expect(inv.baseURL.absoluteString == "https://flick.example.com/services/")
        #expect(inv.baseURL.joining("api/v1/rooms").absoluteString == "https://flick.example.com/services/api/v1/rooms", "joins stay under the prefix")
        #expect(inv.link == sync)
        // Several segments, a port, and a missing trailing slash (tolerated, written back with it).
        let deep = try Invitation.parse(link("a.example:8443", "/x/y.z_~-1?v=1&tls=0", k()))
        #expect(deep.address == "a.example:8443/x/y.z_~-1")
        #expect(deep.baseURL.absoluteString == "http://a.example:8443/x/y.z_~-1/")
        let bare = try Invitation.parse(link("a.example", "/sync?v=1&tls=1", k()))
        #expect(bare.address == "a.example/sync")
        #expect(bare.link.contains("a.example/sync/?v=1"))
        // No prefix: the same as before.
        #expect(try Invitation.parse(testLink).baseURL.absoluteString == "https://sync.example.com/")
    }

    @Test func invalidPrefixesAreRefused() {
        for path in ["//", "/sync//", "//sync/", "/./", "/../", "/a/../b/", "/a b/", "/sy%6ec/", "/é/"] {
            #expect(throws: InviteError.badPath, "\(path)") { try Invitation.parse(link("a.example", "\(path)?v=1&tls=1", k())) }
        }
    }

    @Test func badPortsAndHostsAreRefused() {
        for authority in ["a.example:99999", "a.example:0", "a.example:", "a.example:x", "", "a b", "user@a.example", "a.example:1:2", "[::1", "[nope]:80", "-a.example"] {
            #expect(throws: InviteError.badAddress, "\(authority)") { try Invitation.parse(link(authority, "/?v=1&tls=1", k())) }
        }
    }

    @Test func unreadableKeysAreRefused() {
        let with = { (key: String) in try Invitation.parse(self.link("a.example", "/?v=1&tls=1", "k=\(key)")) }
        let enc = { (s: String) in base64URL(Data(s.utf8)) }
        #expect(throws: InviteError.badKey) { try with("not base64!") }
        #expect(throws: InviteError.badKey, "padding is not allowed") { try with("\(enc(testKey))=") }
        #expect(throws: InviteError.badKey, "non-zero trailing bits") { try with(String(enc(testKey).dropLast()) + "h") }
        #expect(throws: InviteError.badKey, "two parts") { try with(enc("main:default")) }
        #expect(throws: InviteError.badKey, "secret under 32 characters") { try with(enc("main:default:tooshort")) }
        #expect(throws: InviteError.badKey, "space in the kid") { try with(enc("ma in:default:0123456789abcdef0123456789abcdef")) }
    }

    @Test func plainHTTPIsOnlyAcceptableOnALocalNetwork() throws {
        let insecure = { (a: String) in try Invitation.parse(self.link(a, "/?v=1&tls=0", self.k())).isInsecureRemote }
        #expect(try insecure("sync.example.com"))
        #expect(try insecure("8.8.8.8:8787"))
        // Short and zero-padded IPv4 forms are names to the desktop, not private addresses.
        for remote in ["10.1", "127.1", "010.0.0.1"] {
            #expect(try insecure(remote), "\(remote)")
        }
        for local in ["localhost:8787", "192.168.1.20:8787", "10.0.0.5", "172.16.3.4", "nas", "box.local", "[fd00::1]:8787", "[fe80::1]"] {
            #expect(try !insecure(local), "\(local)")
        }
        let https = try Invitation.parse(link("sync.example.com", "/?v=1&tls=1", k()))
        #expect(!https.isInsecureRemote)
    }

    @Test func theSecretNeverShowsInDescriptions() throws {
        let inv = try Invitation.parse(testLink)
        for shown in [String(describing: inv), String(reflecting: inv), String(describing: inv.key), String(reflecting: inv.key)] {
            #expect(!shown.contains("0123456789abcdef"), "\(shown)")
            #expect(!shown.contains("bWFpbjpk"), "\(shown)")
        }
    }
}
