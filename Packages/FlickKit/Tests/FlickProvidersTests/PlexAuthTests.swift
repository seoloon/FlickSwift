import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// The plex.tv sign-in and server discovery. The Rust crate only exercised these by hand
/// (`home.rs` covers the Home members, see `PlexHomeTests`): these tests pin the contract.
@Suite struct PlexAuthTests {
    @Test func identityHeadersCarryTheProductAndTheToken() {
        let headers = PlexStub.identity.headers(token: "tok")
        #expect(headers == [
            "X-Plex-Token": "tok", "X-Plex-Client-Identifier": "test", "X-Plex-Product": "Flick",
            "X-Plex-Version": "0", "X-Plex-Platform": "Windows", "X-Plex-Device-Name": "test",
        ])
    }

    @Test func everyRequestIsIdentified() async throws {
        let (auth, session) = PlexStub.auth { _ in Stub.json(["id": 1, "uuid": "u1", "title": "Antoine"]) }
        _ = try await auth.account(token: "acct")
        let request = try #require(session.requests.first)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Product") == "Flick")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Client-Identifier") == "test")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Device") == "PC")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Client-Profile-Name") == "Generic")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "acct")
    }

    @Test func aPINIsCreatedAndItsBrowserURLBuilt() async throws {
        let (auth, session) = PlexStub.auth { _ in Stub.json(["id": 7, "code": "ABCD", "authToken": NSNull()]) }
        let pin = try await auth.startPin()
        #expect(pin.id == 7)
        #expect(pin.code == "ABCD")
        #expect(pin.authURL.absoluteString == "https://app.plex.tv/auth#?clientID=test&code=ABCD&context%5Bdevice%5D%5Bproduct%5D=Flick")
        let request = try #require(session.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/pins")
        #expect(request.param("strong") == "true")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == nil, "no token before sign-in")
    }

    @Test func shortPinOmitsStrong() async throws {
        let (auth, session) = PlexStub.auth { _ in Stub.json(["id": 7, "code": "ABCD", "authToken": NSNull()]) }
        _ = try await auth.startPin(strong: false)
        let request = try #require(session.requests.first)
        #expect(request.url?.path == "/api/v2/pins")
        #expect(request.param("strong") == nil, "the short code plex.tv/link accepts")
    }

    @Test func pollingWaitsForTheTokenThenReadsTheAccount() async throws {
        let approved = LockedFlag()
        let (auth, session) = PlexStub.auth { request in
            switch request.route {
            case "/api/v2/pins/7":
                return Stub.json(approved.value ? ["id": 7, "code": "ABCD", "authToken": "acct"] : ["id": 7, "code": "ABCD", "authToken": ""])
            case "/api/v2/user":
                return Stub.json(["id": 11, "uuid": "u11", "username": "antoine", "title": "Antoine", "thumb": "https://plex.tv/a.png"])
            default:
                return Stub.empty(404)
            }
        }
        #expect(try await auth.pollPin(id: 7) == nil, "an empty token means not approved yet")
        #expect(session.requests(to: "/api/v2/user").isEmpty)
        approved.value = true
        let account = try #require(try await auth.pollPin(id: 7))
        #expect(account.token == "acct")
        #expect(account.userID == "11")
        #expect(account.username == "Antoine")
        #expect(account.avatar?.absoluteString == "https://plex.tv/a.png")
    }

    @Test func theAccountNameFallsBackToUsernameThenUUID() async throws {
        let (a, _) = PlexStub.auth { _ in Stub.json(["id": 1, "uuid": "u1", "username": "anto"]) }
        #expect(try await a.account(token: "t").username == "anto")
        let (b, _) = PlexStub.auth { _ in Stub.json(["id": 1, "uuid": "u1", "thumb": "not a url"]) }
        let account = try await b.account(token: "t")
        #expect(account.username == "u1")
        #expect(account.avatar == nil)
    }

    @Test func aMemberWithoutATitleIsNamedByUsernameThenUUID() async throws {
        let (auth, _) = PlexStub.auth { _ in
            Stub.json(["users": [
                ["id": 1, "uuid": "u1", "title": "", "username": "anto"],
                ["id": 2, "uuid": "u2", "title": NSNull(), "username": NSNull()],
            ]])
        }
        let members = try await auth.homeUsers(accountToken: "acct")
        #expect(members.map(\.name) == ["anto", "u2"])
        #expect(members.map(\.protected) == [false, false])
        #expect(try await PlexStub.auth { _ in Stub.json([:]) }.auth.homeUsers(accountToken: "a").isEmpty, "no Home: no members")
    }

    @Test func switchWithoutAPINSendsNone() async throws {
        let (auth, session) = PlexStub.auth { _ in Stub.json(["authToken": "t"]) }
        _ = try await auth.switchUser(accountToken: "acct", uuid: "u-admin", pin: nil)
        #expect(session.requests[0].url?.query == nil)
    }

    // MARK: discovery

    private static func resources(_ request: URLRequest) -> (Int, [String: String], Data)? {
        guard request.route == "/api/v2/resources" else { return nil }
        return Stub.json([
            ["name": "Player", "provides": "player", "clientIdentifier": "p1", "connections": []],
            [
                "name": "Home PMS", "provides": "server,pubsub-player", "clientIdentifier": "m1", "productVersion": "1.41.0",
                "accessToken": "srv-token", "owned": true,
                "connections": [
                    ["uri": "https://relay.test:443", "local": false, "relay": true],
                    ["uri": "http://192.168.1.2:32400", "local": true, "relay": false],
                    ["uri": "https://remote.test:32400", "local": false, "relay": false],
                    ["uri": "https://lan.test:32400", "local": true, "relay": false],
                    ["uri": "https://dead.test:32400", "local": true, "relay": false],
                    ["uri": "https://v6.test:32400", "local": false, "relay": false, "IPv6": true],
                ],
            ],
            ["name": "Friend", "provides": "server", "clientIdentifier": "m2", "accessToken": "friend-token", "connections": [["uri": "https://friend.test:32400"]]],
            ["name": "Shared without token", "provides": "server", "clientIdentifier": "m3", "connections": [["uri": "https://nope.test:32400"]]],
            ["name": "Owned without token", "provides": "server", "clientIdentifier": "m4", "owned": true, "connections": [["uri": "ftp://x.test/"], ["uri": "https://mine.test:32400"]]],
        ] as [[String: Any]])
    }

    @Test func discoveryRanksTheConnectionsThatAnswer() async throws {
        let (auth, session) = PlexStub.auth { request in
            if let list = Self.resources(request) { return list }
            guard request.route == "/identity", request.url?.host != "dead.test" else { throw URLError(.cannotConnectToHost) }
            if request.url?.host == "remote.test" { return Stub.empty(500) }
            return Stub.json(["MediaContainer": ["machineIdentifier": "m"]])
        }
        let servers = try await auth.discover(accountToken: "acct")
        #expect(servers.map(\.name) == ["Home PMS", "Friend", "Owned without token"], "players and unusable shared servers are left out")
        #expect(servers[2].accessToken == "acct", "an owned server falls back to the account token")
        #expect(servers[2].reachable.map(\.absoluteString) == ["https://mine.test:32400/"], "only http(s) addresses")
        #expect(session.requests.allSatisfy { $0.url?.host != "nope.test" && $0.url?.scheme != "ftp" }, "nothing is sent to an unusable server or a non-http address")
        let home = servers[0]
        #expect(home.machineID == "m1")
        #expect(home.version == "1.41.0")
        #expect(home.owned)
        #expect(home.accessToken == "srv-token")
        // local https > local http > remote > relay; unreachable and failing ones dropped; like `Url::parse`,
        // addresses end with a slash and lose their default port.
        #expect(home.reachable.map(\.absoluteString) == ["https://lan.test:32400/", "http://192.168.1.2:32400/", "https://v6.test:32400/", "https://relay.test/"])
        #expect(servers[1].accessToken == "friend-token")
        #expect(!servers[1].owned)
        let probes = session.requests(to: "/identity")
        #expect(probes.count == 8)
        #expect(probes.allSatisfy { $0.value(forHTTPHeaderField: "X-Plex-Token") == nil }, "no token to a candidate address")
        #expect(probes.allSatisfy { $0.timeoutInterval == 4 })
    }

    @Test func aServerNoAddressOfWhichAnswersIsReportedHonestly() async throws {
        let (auth, _) = PlexStub.auth { request in
            if let list = Self.resources(request) { return list }
            throw URLError(.cannotConnectToHost)
        }
        let server = try await auth.discover(accountToken: "acct")[0]
        #expect(server.reachable.isEmpty)
        do {
            _ = try PlexAuth.requireReachable(server)
            Issue.record("expected an error")
        } catch {
            guard case .network(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.srvPlexNoRoute.id))
            #expect(text.contains("None of the addresses of Home PMS can be reached from this network. Check that the server is on and remote access is enabled."))
        }
    }

    @Test func theFirstReachableAddressIsTheOneUsed() throws {
        let server = DiscoveredServer(
            name: "pms", machineID: "m", version: nil, accessToken: "t", owned: true,
            reachable: [URL(string: "https://a.test/")!, URL(string: "https://b.test/")!]
        )
        #expect(try PlexAuth.requireReachable(server).absoluteString == "https://a.test/")
    }

    @Test func aTokenNeverAppearsInAnError() async {
        let (auth, _) = PlexStub.auth { _ in throw URLError(.badServerResponse) }
        let error = await thrownError { try await auth.account(token: "SECRET-TOKEN") }
        #expect(error != nil)
        #expect(error.map { "\($0) \($0.message)" }?.contains("SECRET-TOKEN") == false)
        let (status, _) = PlexStub.auth { _ in Stub.empty(500) }
        let serverError = await thrownError { try await status.account(token: "SECRET-TOKEN") }
        #expect(serverError.map { "\($0) \($0.message)" }?.contains("SECRET-TOKEN") == false)
    }
}

/// A flag a `@Sendable` stub reads while the test flips it.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}
