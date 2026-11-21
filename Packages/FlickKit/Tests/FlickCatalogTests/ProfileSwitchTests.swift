import Foundation
import Synchronization
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

/// A registry on a temporary `Store` whose network is `handler`, fake
/// providers, and the profile service over both (mode B unless told otherwise).
@MainActor
private struct Rig {
    let store: Store
    let backend = MemoryBackend()
    let catalog: Catalog
    let registry: ServerRegistry
    let profiles: ProfileService
    let network: StubSession

    /// `servers` are stored with a token each; `plexAccount` is the plex.tv
    /// account token in the keychain.
    init(
        servers: [ServerDescriptor], discovered: [DiscoveredUser] = [], plexAccount: String? = nil,
        clock: any Clock<Duration> = ContinuousClock(), handler: @escaping StubHandler
    ) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-\(UUID().uuidString)")
        let store = try Store(paths: Paths(root: dir))
        try store.saveServers(servers)
        var config = ProfilesConfig()
        config.enabled = true
        config.mode = .serverUsers
        config.discovered = discovered
        try store.saveProfiles(config)
        for d in servers { try Secrets.storeToken("token-\(d.name)", for: d.id, in: backend) }
        if let plexAccount { try Secrets.store(plexAccount, key: ServerRegistry.plexAccountKey, in: backend) }
        self.store = store
        network = StubSession(handler)
        catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        registry = ServerRegistry(
            store: store, secrets: backend, catalog: catalog, http: network.client(),
            makeProvider: { d, _, _ in FakeProvider(descriptor: d) }
        )
        profiles = ProfileService(store: store, registry: registry, settings: { store.loadSettings() }, clock: clock)
    }

    var loaded: [ServerID] {
        get async { await catalog.providers.map(\.descriptor.id) }
    }

    func id(_ name: String) throws -> ProfileID {
        try #require(profiles.state.profiles.first { $0.name == name }).id
    }

    func card(_ name: String) -> ProfileCard? {
        profiles.state.profiles.first { $0.name == name }
    }

    /// The stored connection of user `userID`.
    func connection(user userID: String) -> ServerDescriptor? {
        registry.descriptors.first { $0.user.id == userID }
    }

    func requests(_ path: String) -> [URLRequest] {
        network.requests.filter { $0.url?.path == path }
    }
}

private func json(_ object: Any, status: Int = 200) -> (Int, [String: String], Data) {
    (status, ["Content-Type": "application/json"], (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
}

private func empty(_ status: Int) -> (Int, [String: String], Data) { (status, [:], Data()) }

private func query(_ request: URLRequest, _ name: String) -> String? {
    request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
}

private func body(_ request: URLRequest) -> [String: String] {
    request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
}

private func jellyfin(_ name: String, user: String, remote: String? = nil) -> ServerDescriptor {
    ServerDescriptor(
        id: ServerID(), kind: .jellyfin, name: name, remoteID: remote ?? "srv-\(name)",
        baseURL: URL(string: "http://\(name.lowercased()).local/")!,
        user: UserProfile(id: user.lowercased(), name: user))
}

/// The account owner's connection to the Plex server "Plexbox" (machine-1).
private func plexOwner() -> ServerDescriptor {
    ServerDescriptor(
        id: ServerID(), kind: .plex, name: "Plexbox", remoteID: "machine-1",
        baseURL: URL(string: "http://plexbox.local:32400/")!,
        user: UserProfile(id: "1", name: "Owner", isAdmin: true))
}

private func publicUser(_ server: ServerDescriptor, _ name: String, password: Bool = false) -> DiscoveredUser {
    DiscoveredUser(server: server.id, kind: .jellyfin, remoteUserID: name.lowercased(), name: name, hasPassword: password, protected: false)
}

private func member(_ server: ServerDescriptor, id: String, _ name: String, protected: Bool) -> DiscoveredUser {
    DiscoveredUser(
        server: server.id, kind: .plex, remoteUserID: id, switchID: "u-\(name.lowercased())", name: name,
        hasPassword: false, protected: protected)
}

/// plex.tv and the Plexbox server: `acct` is the account token, each member's
/// switch gives `<name>-token`, whose `resources` list Plexbox (and a server
/// Flick does not know) with `<name>-server` as access token.
private final class PlexNetwork: Sendable {
    /// The PIN plex.tv accepts for protected members.
    let pin = "1234"
    /// Set: the account's own sign-in has expired.
    let expired = Mutex(false)

    func answer(_ request: URLRequest) -> (Int, [String: String], Data)? {
        guard let url = request.url else { return nil }
        let token = request.value(forHTTPHeaderField: "X-Plex-Token")
        switch (url.host, url.path) {
        case ("plex.tv", "/api/v2/user"):
            return expired.withLock({ $0 }) || token != "acct" ? empty(401) : json(["id": 1, "uuid": "u-owner", "title": "Owner"])
        case ("plex.tv", "/api/v2/home/users"):
            return token == "acct" ? json(["users": [
                ["id": 1, "uuid": "u-owner", "title": "Owner", "admin": true, "protected": false],
                ["id": 12, "uuid": "u-kid", "title": "Kid", "admin": false, "protected": true],
            ]]) : empty(401)
        case ("plex.tv", let path) where path.hasPrefix("/api/v2/home/users/") && path.hasSuffix("/switch"):
            let name = path.split(separator: "/")[4].dropFirst(2)
            let protected = name != "owner"
            if token != "acct" || (protected && query(request, "pin") != pin) { return empty(401) }
            return json(["id": 12, "uuid": "u-\(name)", "authToken": "\(name)-token"])
        case ("plex.tv", "/api/v2/resources"):
            guard let token, token.hasSuffix("-token") else { return empty(401) }
            let name = token.dropLast("-token".count)
            let connection: [String: Any] = ["uri": "http://plexbox.local:32400", "local": true, "relay": false]
            return json([
                ["name": "Plexbox", "clientIdentifier": "machine-1", "provides": "server", "owned": false,
                 "accessToken": "\(name)-server", "productVersion": "1.40", "connections": [connection]],
                ["name": "Elsewhere", "clientIdentifier": "machine-9", "provides": "server", "owned": false,
                 "accessToken": "\(name)-other", "connections": [["uri": "http://elsewhere.local:32400", "local": true, "relay": false]]],
            ])
        case (_, "/identity"):
            return json(["MediaContainer": ["machineIdentifier": "machine"]])
        default:
            return nil
        }
    }
}

/// The error `body` throws, `nil` when it does not.
@MainActor private func failure(_ body: () async throws -> Void) async -> FlickError? {
    do {
        try await body()
        return nil
    } catch {
        return error as? FlickError ?? .other("not a FlickError: \(error)")
    }
}

@MainActor @Suite struct ProfileSwitchTests {
    // MARK: Discovery

    @Test func discoveryKeepsTheLastListOfAServerThatDoesNotAnswer() async throws {
        let a = jellyfin("A", user: "Ann")
        // A second connection to the same physical server: asked once.
        let a2 = jellyfin("A2", user: "Cat", remote: a.remoteID)
        let b = jellyfin("B", user: "Bob")
        let rig = try Rig(servers: [a, a2, b], discovered: [publicUser(a, "Gone"), publicUser(b, "Zoe")]) { request in
            switch (request.url?.host, request.url?.path) {
            case ("a.local", "/Users/Public"):
                return json([["Id": "dan", "Name": "Dan", "HasPassword": false], ["Id": "ann", "Name": "Ann", "HasPassword": true]])
            case ("b.local", _): throw URLError(.cannotConnectToHost)
            default: return empty(404)
            }
        }
        #expect(rig.card("Zoe")?.accounts.first?.state == .pending, "the picker paints the last list at once")

        let state = await rig.profiles.discover()

        #expect(rig.requests("/Users/Public").count == 2, "one call per physical server")
        let stored = rig.store.loadProfiles().discovered
        #expect(stored.map(\.name) == ["Dan", "Ann", "Zoe"], "A's new list, B's last one")
        #expect(stored.first { $0.name == "Ann" }?.hasPassword == true)
        #expect(rig.profiles.offline == [b.id])
        #expect(state == rig.profiles.state)
        #expect(state.profiles.first { $0.name == "Zoe" }?.accounts.first?.state == .offline)
        #expect(state.profiles.first { $0.name == "Bob" }?.accounts.first?.state == .offline)
        #expect(state.profiles.first { $0.name == "Dan" }?.accounts.first?.state == .pending)
        #expect(!state.profiles.contains { $0.name == "Gone" }, "a user the server no longer lists leaves")

        // B answers again: no longer offline.
        let back = try Rig(servers: [b], discovered: [publicUser(b, "Zoe")]) { _ in json([["Id": "zoe", "Name": "Zoe"]]) }
        _ = await back.profiles.discover()
        #expect(back.profiles.offline.isEmpty)
    }

    @Test func aSlowServerNeverHoldsThePickerPastThreeSeconds() async throws {
        let a = jellyfin("A", user: "Ann"), slow = jellyfin("Slow", user: "Sam")
        let clock = ManualClock()
        let rig = try Rig(servers: [a, slow], discovered: [publicUser(slow, "Zoe")], clock: clock) { request in
            if request.url?.host == "slow.local" { throw StubNoAnswer() }
            return json([["Id": "dan", "Name": "Dan"]])
        }
        let started = ContinuousClock.now
        let done = Mutex(false)
        let discovery = Task { @MainActor in
            let state = await rig.profiles.discover()
            done.withLock { $0 = true }
            return state
        }
        // A answered (its deadline is gone); the slow server's deadline runs.
        await eventually { rig.network.requests.count == 2 && clock.pending == 1 }
        #expect(clock.pending == 1)

        clock.advance(by: .milliseconds(2900))
        try await Task.sleep(for: .milliseconds(50))
        #expect(!done.withLock { $0 }, "still within the 3 s")

        clock.advance(by: .milliseconds(100))
        let state = await discovery.value
        #expect(ContinuousClock.now - started < .seconds(4))
        #expect(rig.profiles.offline == [slow.id])
        #expect(rig.store.loadProfiles().discovered.map(\.name) == ["Dan", "Zoe"])
        #expect(state.profiles.first { $0.name == "Zoe" }?.accounts.first?.state == .offline)
    }

    /// The picker went away mid-discovery (its task is cancelled): nobody
    /// answered because nobody waited, so nothing is marked offline or saved.
    @Test func aCancelledDiscoveryWritesNothing() async throws {
        let slow = jellyfin("Slow", user: "Sam")
        let clock = ManualClock()
        let rig = try Rig(servers: [slow], discovered: [publicUser(slow, "Zoe")], clock: clock) { _ in throw StubNoAnswer() }
        let before = rig.store.loadProfiles()
        let discovery = Task { @MainActor in await rig.profiles.discover() }
        await eventually { rig.network.requests.count == 1 && clock.pending == 1 }

        discovery.cancel()
        _ = await discovery.value
        #expect(rig.profiles.offline.isEmpty)
        #expect(rig.store.loadProfiles() == before)
        #expect(rig.card("Zoe")?.accounts.first?.state == .pending)
    }

    @Test func plexWithoutAnAccountTokenKeepsItsMembers() async throws {
        let owner = plexOwner()
        let kid = member(owner, id: "12", "Kid", protected: true)
        let plex = PlexNetwork()
        let rig = try Rig(servers: [owner], discovered: [member(owner, id: "1", "Owner", protected: false), kid]) { plex.answer($0) ?? empty(404) }

        let state = await rig.profiles.discover()

        #expect(rig.network.requests.isEmpty, "plex.tv is not asked without a token")
        #expect(rig.store.loadProfiles().discovered.contains(kid), "kept, with its protected flag")
        #expect(rig.profiles.offline == [owner.id])
        let card = try #require(state.profiles.first { $0.name == "Kid" })
        #expect(card.accounts.first?.plexPin == true)
        #expect(card.accounts.first?.state == .offline)

        // With the token, the Home answers.
        let signed = try Rig(servers: [owner], discovered: [kid], plexAccount: "acct") { plex.answer($0) ?? empty(404) }
        _ = await signed.profiles.discover()
        #expect(signed.profiles.offline.isEmpty)
        #expect(signed.store.loadProfiles().discovered.map(\.remoteUserID) == ["1", "12"])
        #expect(signed.store.loadProfiles().discovered.allSatisfy { $0.server == owner.id && $0.switchID != nil })
    }

    // MARK: Switching

    @Test func switchingSignsInAPasswordlessJellyfinUser() async throws {
        let a = jellyfin("A", user: "Ann")
        let rig = try Rig(servers: [a], discovered: [publicUser(a, "Dan"), publicUser(a, "Eve", password: true)]) { request in
            switch request.url?.path {
            case "/Users/AuthenticateByName":
                return json([
                    "User": ["Id": "dan", "Name": "Dan", "Policy": ["IsAdministrator": false]],
                    "AccessToken": "dan-token", "ServerId": a.remoteID,
                ])
            case "/System/Info/Public":
                return json(["ServerName": "A", "Version": "10.10.0", "Id": a.remoteID, "ProductName": "Jellyfin Server"])
            default:
                return empty(404)
            }
        }

        // A user with a password signs in from the profile sheet, not here.
        let eve = try await rig.profiles.switchTo(try rig.id("Eve"), pin: nil, plexPin: nil)
        #expect(eve.failed.isEmpty)
        #expect(rig.requests("/Users/AuthenticateByName").isEmpty)

        let dan = try rig.id("Dan")
        let outcome = try await rig.profiles.switchTo(dan, pin: nil, plexPin: nil)

        #expect(outcome.failed.isEmpty)
        let login = try #require(rig.requests("/Users/AuthenticateByName").first)
        #expect(body(login) == ["Username": "Dan", "Pw": ""])
        let connection = try #require(rig.connection(user: "dan"))
        #expect(connection.remoteID == a.remoteID && connection.baseURL == a.baseURL && !connection.homeMember)
        #expect(try Secrets.loadToken(for: connection.id, in: rig.backend) == "dan-token")
        #expect(rig.profiles.activeID == dan)
        #expect(await rig.loaded == [connection.id], "only Dan's connection loads")
        #expect(rig.card("Dan")?.accounts.first?.state == .connected)
    }

    @Test func aProtectedPlexMemberNeedsThePlexPinEveryTime() async throws {
        let owner = plexOwner()
        let plex = PlexNetwork()
        let rig = try Rig(
            servers: [owner], discovered: [member(owner, id: "1", "Owner", protected: false), member(owner, id: "12", "Kid", protected: true)],
            plexAccount: "acct") { plex.answer($0) ?? empty(404) }
        let kid = try rig.id("Kid"), ownerProfile = try rig.id("Owner")
        let switches = { rig.network.requests.filter { $0.url?.path.hasSuffix("/switch") == true } }

        // First time: the switch signs Kid in on the servers Flick already has.
        let first = try await rig.profiles.switchTo(kid, pin: nil, plexPin: "1234")
        #expect(first.failed.isEmpty)
        #expect(switches().count == 1)
        #expect(switches().first.flatMap { query($0, "pin") } == "1234")
        #expect(switches().first?.value(forHTTPHeaderField: "X-Plex-Token") == "acct")
        let connection = try #require(rig.connection(user: "12"))
        #expect(connection.homeMember && connection.remoteID == "machine-1" && !connection.user.isAdmin)
        #expect(connection.user.name == "Kid")
        #expect(!rig.registry.descriptors.contains { $0.remoteID == "machine-9" }, "only servers already configured")
        #expect(try Secrets.loadToken(for: connection.id, in: rig.backend) == "kid-server")
        #expect(try Secrets.load(key: ServerRegistry.plexUserKey("12"), in: rig.backend) == "kid-token", "Kid's Watchlist")
        #expect(await rig.loaded == [connection.id])

        // The owner is not protected and already signed in: plex.tv is not asked.
        _ = try await rig.profiles.switchTo(ownerProfile, pin: nil, plexPin: nil)
        #expect(switches().count == 1)
        #expect(await rig.loaded == [owner.id])

        // Back to Kid without the PIN: skipped, plex.tv not asked, nothing loads.
        let skipped = try await rig.profiles.switchTo(kid, pin: nil, plexPin: nil)
        #expect(skipped.failed == ["Plexbox"])
        #expect(switches().count == 1)
        #expect(rig.profiles.activeID == kid)
        #expect(await rig.loaded.isEmpty)

        // With it, plex.tv checks it again.
        let again = try await rig.profiles.switchTo(kid, pin: nil, plexPin: "1234")
        #expect(again.failed.isEmpty)
        #expect(switches().count == 2)
        #expect(rig.connection(user: "12")?.id == connection.id, "the same connection")
        #expect(await rig.loaded == [connection.id])
    }

    @Test func aWrongPlexPinIsWrongPinButAnExpiredAccountIsAFailedServer() async throws {
        let owner = plexOwner()
        let plex = PlexNetwork()
        let rig = try Rig(
            servers: [owner], discovered: [member(owner, id: "1", "Owner", protected: false), member(owner, id: "12", "Kid", protected: true)],
            plexAccount: "acct") { plex.answer($0) ?? empty(404) }
        let kid = try rig.id("Kid"), ownerProfile = try rig.id("Owner")
        _ = try await rig.profiles.switchTo(ownerProfile, pin: nil, plexPin: nil)

        #expect(await failure { _ = try await rig.profiles.switchTo(kid, pin: nil, plexPin: "0000") } == .wrongPin)
        #expect(rig.profiles.activeID == ownerProfile, "a refused switch changes nothing")
        #expect(await rig.loaded == [owner.id])
        #expect(rig.connection(user: "12") == nil)

        // plex.tv refuses because the account's own sign-in expired: not the PIN's fault.
        plex.expired.withLock { $0 = true }
        let outcome = try await rig.profiles.switchTo(kid, pin: nil, plexPin: "0000")
        #expect(outcome.failed == ["Plexbox"])
        #expect(rig.profiles.activeID == kid)
        #expect(await rig.loaded.isEmpty)
    }

    @Test func verifiedPlexUsersAreReplacedNotMergedOnSwitch() async throws {
        let owner = plexOwner()
        let plex = PlexNetwork()
        let rig = try Rig(
            servers: [owner],
            discovered: [
                member(owner, id: "1", "Owner", protected: false), member(owner, id: "12", "Kid", protected: true),
                member(owner, id: "13", "Teen", protected: true),
            ],
            plexAccount: "acct") { plex.answer($0) ?? empty(404) }

        _ = try await rig.profiles.switchTo(try rig.id("Kid"), pin: nil, plexPin: "1234")
        let kid = try #require(rig.connection(user: "12"))
        #expect(rig.profiles.verifiedPlex == [kid.id])

        _ = try await rig.profiles.switchTo(try rig.id("Teen"), pin: nil, plexPin: "1234")
        let teen = try #require(rig.connection(user: "13"))
        #expect(rig.profiles.verifiedPlex == [teen.id], "Kid's check does not carry over")
        #expect(await rig.loaded == [teen.id])

        _ = try await rig.profiles.switchTo(try rig.id("Owner"), pin: nil, plexPin: nil)
        #expect(rig.profiles.verifiedPlex.isEmpty)
        // Multi-user off: Home members need a check from this run again.
        try await rig.profiles.configure(enabled: false, mode: .serverUsers, askOnStartup: true, pin: nil)
        #expect(await rig.loaded == [owner.id])
    }

    @Test func removingTheOwnersConnectionKeepsAProtectedMemberGated() async throws {
        // Discovery points both members at the owner's connection, the first
        // one to Plexbox; Kid already signed in on it as a Home member.
        let owner = plexOwner()
        let kidConnection = ServerDescriptor(
            id: ServerID(), kind: .plex, name: "Plexbox", remoteID: "machine-1",
            baseURL: URL(string: "http://plexbox.local:32400/")!,
            user: UserProfile(id: "12", name: "Kid"), homeMember: true)
        let plex = PlexNetwork()
        let rig = try Rig(
            servers: [owner, kidConnection],
            discovered: [member(owner, id: "1", "Owner", protected: false), member(owner, id: "12", "Kid", protected: true)],
            plexAccount: "acct") { plex.answer($0) ?? empty(404) }
        let kid = try rig.id("Kid")

        try await rig.registry.remove(owner.id)

        #expect(rig.store.loadProfiles().discovered.allSatisfy { $0.server == kidConnection.id }, "moved onto what is left of Plexbox")
        #expect(rig.card("Kid")?.accounts.map(\.plexPin) == [true])
        let skipped = try await rig.profiles.switchTo(kid, pin: nil, plexPin: nil)
        #expect(skipped.failed == ["Plexbox"])
        #expect(await rig.loaded.isEmpty, "no Plex PIN, nothing loads")
        try await rig.profiles.configure(enabled: true, mode: .serverUsers, askOnStartup: false, pin: nil)
        #expect(rig.store.loadProfiles().lastProfile == kid)
        #expect(await rig.profiles.resumeLastProfile() == false, "Kid's Plex PIN is typed")
        try await rig.profiles.configure(enabled: false, mode: .serverUsers, askOnStartup: false, pin: nil)
        #expect(await rig.loaded.isEmpty, "multi-user off, still gated")
    }

    @Test func removingThePlexServersLastConnectionDropsItsUsers() async throws {
        let owner = plexOwner()
        let a = jellyfin("A", user: "Ann")
        let rig = try Rig(
            servers: [owner, a],
            discovered: [member(owner, id: "12", "Kid", protected: true), publicUser(a, "Dan")]) { _ in empty(404) }

        try await rig.registry.remove(owner.id)

        #expect(rig.store.loadProfiles().discovered.map(\.remoteUserID) == ["dan"])
    }

    @Test func aSecondSwitchWhileOneRunsIsBusy() async throws {
        let a = jellyfin("A", user: "Ann")
        let rig = try Rig(servers: [a], discovered: [publicUser(a, "Dan")]) { request in
            if request.url?.path == "/Users/AuthenticateByName" { throw StubNoAnswer() }
            return empty(404)
        }
        let dan = try rig.id("Dan"), ann = try rig.id("Ann")
        let first = Task { @MainActor in try await rig.profiles.switchTo(dan, pin: nil, plexPin: nil) }
        await eventually { !rig.requests("/Users/AuthenticateByName").isEmpty }

        #expect(await failure { _ = try await rig.profiles.switchTo(ann, pin: nil, plexPin: nil) }
            == .invalid(FlickCode.profBusy.tag("A profile switch is already in progress.")))
        #expect(rig.profiles.activeID == nil)

        // The sign-in gives up: the first switch ends, Dan's server failed.
        first.cancel()
        #expect(try await first.value.failed == ["A"])
        #expect(rig.profiles.activeID == dan)

        let next = try await rig.profiles.switchTo(ann, pin: nil, plexPin: nil)
        #expect(next.failed.isEmpty)
        #expect(await rig.loaded == [a.id])
    }
}
