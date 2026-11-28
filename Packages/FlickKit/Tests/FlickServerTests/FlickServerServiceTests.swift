import Foundation
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickTestSupport
@testable import FlickServer

// Port of `flickserver_add_invitation` (DESK `app/src/commands/flickserver.rs`),
// `Hub::diagnose` and `Hub::identity` (DESK `app/src/flicksync.rs`).
@MainActor @Suite struct FlickServerServiceTests {
    /// A FlickSync that answers `/ready` with `ready`.
    private func server(ready: Int) -> HTTPClient {
        .stubbed { request in
            let json = ["Content-Type": "application/json"]
            switch request.url?.path ?? "" {
            case "/health": return (200, json, Data(#"{"status":"ok"}"#.utf8))
            case "/ready": return (ready, json, Data("{}".utf8))
            default: return (404, json, Data(#"{"error":{"code":"ROOM_NOT_FOUND","message":"x"}}"#.utf8))
            }
        }
    }

    private func service(_ backend: any SecretsBackend, ready: Int, enabled: Bool = true) -> FlickServerService {
        let http = server(ready: ready)
        return FlickServerService(
            link: ServerLink(secrets: backend),
            http: { http },
            identity: { FlickServer.Identity(userID: "device-1", displayName: "Ana") },
            enabled: { enabled }
        )
    }

    @Test func addingKeepsTheLinkOnlyWhenTheServerIsReady() async throws {
        let backend = MemoryBackend()
        let notReady = service(backend, ready: 503)
        #expect(await notReady.diagnose().checks.first?.detail == "Watch together isn't set up.")
        #expect(notReady.token() == nil)

        let refused = try await notReady.add(link: testLink)
        #expect(!refused.saved && refused.saveFailure == nil)
        let invitation = try Invitation.parse(testLink)
        #expect(refused.info == InvitationInfo(invitation))
        #expect(notReady.info == nil && notReady.invitation == nil)
        #expect(try backend.get(key: ServerLink.entry) == nil)

        let ready = service(backend, ready: 200)
        let added = try await ready.add(link: testLink)
        #expect(added.saved && added.report.reachableAndReady && added.saveFailure == nil)
        #expect(ready.info?.address == "sync.example.com")
        #expect(try backend.get(key: ServerLink.entry) == testLink)
        // A one-hour token, signed with the saved key.
        let parts = try #require(ready.token()).split(separator: ".")
        #expect(parts.count == 3)
        let claims = try #require(base64URLDecode(parts[1]))
        let json = try #require(try JSONSerialization.jsonObject(with: claims) as? [String: Any])
        #expect((json["exp"] as? Int).flatMap { exp in (json["iat"] as? Int).map { exp - $0 } } == 3600)

        // A new service finds the saved link; disabled, its connection test still says it isn't set up.
        let reopened = service(backend, ready: 200, enabled: false)
        #expect(reopened.info == ready.info)
        #expect(await reopened.diagnose().checks.first?.status == .failed)
        #expect(await ready.diagnose().passed)

        await #expect(throws: InviteError.notAnInvitation) { try await ready.add(link: "https://example.com") }
        try ready.clear()
        #expect(ready.info == nil && ready.token() == nil)
        #expect(try backend.get(key: ServerLink.entry) == nil)
    }

    /// A Keychain that refuses every write.
    private struct RefusingBackend: SecretsBackend {
        struct Refused: Error {}
        func set(_ secret: String, key: String) throws { throw Refused() }
        func get(key: String) throws -> String? { nil }
        func remove(key: String) throws {}
    }

    @Test func aLinkTheKeychainRefusesIsNotReportedAsKept() async throws {
        let s = service(RefusingBackend(), ready: 200)
        let added = try await s.add(link: testLink)
        #expect(added.report.reachableAndReady)
        #expect(!added.saved)
        let failure = try #require(added.saveFailure)
        #expect(failure.code == FlickCode.stoSecretSave.id)
        #expect(s.info == nil && s.invitation == nil && s.token() == nil)
    }

    @Test func infoNeverCarriesTheKey() async throws {
        let s = service(MemoryBackend(), ready: 200)
        let added = try await s.add(link: testLink)
        let info = try #require(s.info)
        for shown in [String(describing: info), String(reflecting: info), String(describing: added), String(reflecting: added)] {
            #expect(!shown.contains("0123456789abcdef"), "\(shown)")
            #expect(!shown.contains("bWFpbjpk"), "\(shown)")
        }
    }

    @Test func theNameFallsBackToProfileThenAccountThenFlick() {
        func name(_ d: String?, _ p: String?, _ a: String?) -> String {
            FlickServerService.identity(displayName: d, profileName: p, accountName: a, deviceID: "dev").displayName
        }
        #expect(name("  Ana  ", "Profile", "Account") == "Ana")
        #expect(name("   ", "Profile", "Account") == "Profile")
        #expect(name(nil, nil, "Account") == "Account")
        #expect(name(nil, nil, nil) == "Flick")
        #expect(name(String(repeating: "\u{E9}", count: 80), nil, nil) == String(repeating: "\u{E9}", count: 64))
        #expect(FlickServerService.identity(displayName: nil, profileName: nil, accountName: nil, deviceID: "ab c/d").userID == "abcd")
    }
}
