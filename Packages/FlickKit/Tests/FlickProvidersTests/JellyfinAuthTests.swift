import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of the `#[test]` of `DESK/crates/providers/jellyfin/src/auth.rs`, plus the
/// connection rules the desktop only exercised by hand.
@Suite struct JellyfinAuthTests {
    @Test func headerFormat() {
        let id = JellyfinIdentity(device: "Desk\"top", deviceId: "abc", version: "0.1.0")
        #expect(id.header(token: "tok") == #"MediaBrowser Client="Flick", Device="Desktop", DeviceId="abc", Version="0.1.0", Token="tok""#)
        #expect(id.header(token: nil) == #"MediaBrowser Client="Flick", Device="Desktop", DeviceId="abc", Version="0.1.0""#)
        #expect(id.client == "Flick")
    }

    private static var publicInfo: [String: Any] { ["ServerName": "Home", "Version": "10.10.3", "Id": "srv1", "ProductName": "Jellyfin Server"] }

    @Test func probeAcceptsBareHostTrailingSlashAndPrefix() async throws {
        let (bare, bareSession) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        let (url, info) = try await bare.probe("watch.example")
        #expect(url.absoluteString == "https://watch.example/")
        #expect(info.id == "srv1")
        #expect(bareSession.requests.first?.url?.absoluteString == "https://watch.example/System/Info/Public")

        let (prefixed, prefixedSession) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        let (prefixURL, _) = try await prefixed.probe("https://h/jellyfin/")
        #expect(prefixURL.absoluteString == "https://h/jellyfin/")
        #expect(prefixedSession.requests.map { $0.url?.path } == ["/jellyfin/System/Info/Public"])

        let (spaced, _) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        #expect(try await spaced.probe("  https://h/jellyfin  ").0.absoluteString == "https://h/jellyfin/")
    }

    @Test func probeFallsBackToHTTPWhenHTTPSFails() async throws {
        let (auth, session) = Stub.auth { request in
            if request.url?.scheme == "https" { throw URLError(.cannotConnectToHost) }
            return Stub.json(Self.publicInfo)
        }
        let (url, _) = try await auth.probe("192.168.1.10:8096")
        #expect(url.absoluteString == "http://192.168.1.10:8096/")
        #expect(session.requests.map { $0.url?.scheme } == ["https", "http"])
    }

    @Test func probeTriesOnlyTheGivenSchemeWhenExplicit() async throws {
        let (auth, session) = Stub.auth { _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: FlickError.self) { _ = try await auth.probe("http://jf.test") }
        #expect(session.requests.count == 1)
    }

    @Test func probeRejectsAServerThatIsNotJellyfin() async throws {
        let (auth, _) = Stub.auth { _ in Stub.json(["Id": "x", "ProductName": "Plex Media Server"]) }
        do {
            _ = try await auth.probe("https://plex.test")
            Issue.record("expected an error")
        } catch {
            guard case .protocol(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.srvNotJellyfin.id))
            #expect(text.contains("answered, but it is not a Jellyfin server."))
        }
    }

    /// `servers.json` is plain text: a `user:password@` typed into the address is dropped, never stored or shown.
    @Test func probeDropsCredentialsTypedIntoTheAddress() async throws {
        let (auth, session) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        let (url, _) = try await auth.probe("https://kid:hunter2@jf.example:8920/jellyfin")
        #expect(url.absoluteString == "https://jf.example:8920/jellyfin/")
        #expect(session.requests.first?.url?.absoluteString == "https://jf.example:8920/jellyfin/System/Info/Public")

        let (plex, _) = Stub.auth { _ in Stub.json(["Id": "x", "ProductName": "Plex Media Server"]) }
        do {
            _ = try await plex.probe("https://kid:hunter2@plex.test")
            Issue.record("expected an error")
        } catch {
            #expect(!error.message.contains("hunter2") && !error.message.contains("kid"))
        }

        let (nonsense, _) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        do {
            _ = try await nonsense.probe("kid:hunter2@not a server")
            Issue.record("expected an error")
        } catch {
            #expect(!error.message.contains("hunter2"), "the address message never echoes a password")
        }
    }

    @Test func probeRejectsNonsenseWithTheAddressMessage() async throws {
        let (auth, session) = Stub.auth { _ in Stub.json(Self.publicInfo) }
        do {
            _ = try await auth.probe("not a server")
            Issue.record("expected an error")
        } catch {
            guard case .invalid(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.netAddress.id))
            #expect(text.contains("\"not a server\" is not a server address. Use something like https://my-server:8920."))
        }
        #expect(session.requests.isEmpty)
    }

    @Test func loginBuildsASessionFromTheAuthenticationAndPublicInfo() async throws {
        let (auth, session) = Stub.auth { request in
            switch request.route {
            case "/jf/Users/AuthenticateByName":
                return Stub.json([
                    "User": ["Id": "u1", "Name": "Antoine", "Policy": ["IsAdministrator": true]],
                    "AccessToken": "TOKEN", "ServerId": "srv1",
                ])
            case "/jf/System/Info/Public":
                return Stub.json(Self.publicInfo)
            default:
                return Stub.empty(404)
            }
        }
        let s = try await auth.login(base: URL(string: "https://h/jf/")!, username: "Antoine", password: "pw")
        #expect(s.token == "TOKEN")
        #expect((s.userID, s.userName, s.isAdmin) == ("u1", "Antoine", true))
        #expect((s.serverID, s.serverName, s.version) == ("srv1", "Home", "10.10.3"))
        let login = try #require(session.requests.first)
        #expect(login.httpMethod == "POST")
        #expect(login.url?.path == "/jf/Users/AuthenticateByName")
        #expect(login.value(forHTTPHeaderField: "Authorization") == Stub.identity.header(token: nil))
        let body = try #require(login.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["Username": "Antoine", "Pw": "pw"])
    }

    @Test func loginErrorNeverContainsPassword() async throws {
        let password = "s3cr3t-P@ss\"word&=1"
        let failures: [StubHandler] = [
            { _ in Stub.empty(401) },
            { _ in Stub.empty(403) },
            { _ in Stub.empty(500) },
            { _ in (200, [:], Data("not json \(password)".utf8)) },
            { _ in throw URLError(.timedOut) },
            { _ in throw URLError(.cannotConnectToHost) },
            { _ in throw URLError(.secureConnectionFailed) },
            { _ in throw URLError(.badServerResponse) },
        ]
        for handler in failures {
            let (auth, _) = Stub.auth(handler)
            do {
                _ = try await auth.login(base: URL(string: "https://jf.test/")!, username: "Antoine", password: password)
                Issue.record("expected an error")
            } catch {
                let shown = ["\(error)", error.message, error.localizedDescription, String(reflecting: error)]
                for text in shown {
                    #expect(!text.contains(password))
                    #expect(!text.contains("s3cr3t"))
                }
            }
        }
    }

    @Test func quickConnectStartMapsRefusalToTheTurnedOffMessage() async throws {
        for status in [401, 403] {
            let (auth, _) = Stub.auth { _ in Stub.empty(status) }
            do {
                _ = try await auth.quickConnectStart(base: URL(string: "https://jf.test/")!)
                Issue.record("expected an error")
            } catch {
                guard case .unsupported(let text) = error else { Issue.record("wrong error \(error)"); return }
                #expect(text.contains(FlickCode.authQuickConnect.id))
                #expect(text.contains("Quick Connect is turned off on this Jellyfin server. Sign in with a user name and password."))
            }
        }
    }

    @Test func quickConnectStartThenPollUntilApproved() async throws {
        let (auth, session) = Stub.auth { request in
            switch request.route {
            case "/QuickConnect/Initiate":
                return Stub.json(["Secret": "sec", "Code": "123456", "Authenticated": false])
            case "/QuickConnect/Connect":
                return request.param("secret") == "sec" ? Stub.json(["Secret": "sec", "Code": "123456", "Authenticated": request.param("approved") == nil && Self.polls.next()]) : Stub.empty(404)
            case "/Users/AuthenticateWithQuickConnect":
                return Stub.json(["User": ["Id": "u1", "Name": "A"], "AccessToken": "T", "ServerId": "s"])
            case "/System/Info/Public":
                return Stub.json(Self.publicInfo)
            default:
                return Stub.empty(404)
            }
        }
        let base = URL(string: "https://jf.test/")!
        let start = try await auth.quickConnectStart(base: base)
        #expect((start.secret, start.code, start.authenticated) == ("sec", "123456", false))
        #expect(try await auth.quickConnectPoll(base: base, secret: "sec") == nil)
        let s = try #require(try await auth.quickConnectPoll(base: base, secret: "sec"))
        #expect((s.token, s.userID, s.isAdmin, s.serverName) == ("T", "u1", false, "Home"))
        #expect(session.requests(to: "/Users/AuthenticateWithQuickConnect").count == 1)
    }

    /// Answers `false` once, then `true`.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Bool { lock.lock(); defer { lock.unlock() }; n += 1; return n > 1 }
    }
    private static let polls = Counter()
}
