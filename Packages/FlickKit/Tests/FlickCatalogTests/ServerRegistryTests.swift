import Foundation
import Synchronization
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

/// What the injected provider factory was asked to build.
private final class Built: Sendable {
    private let state = Mutex<[(ServerID, String)]>([])
    /// Set: the factory throws (a provider that cannot be built).
    let fail = Mutex(false)
    func record(_ d: ServerDescriptor, _ token: String) { state.withLock { $0.append((d.id, token)) } }
    var all: [(ServerID, String)] { state.withLock { $0 } }
}

/// A credential store whose deletions can be made to fail.
private final class FlakyBackend: SecretsBackend {
    let inner = MemoryBackend()
    let failRemove = Mutex(false)
    func set(_ secret: String, key: String) throws { try inner.set(secret, key: key) }
    func get(key: String) throws -> String? { try inner.get(key: key) }
    func remove(key: String) throws {
        if failRemove.withLock({ $0 }) { throw FlickError.storage("keychain down") }
        try inner.remove(key: key)
    }
}

@MainActor
private struct Rig {
    let registry: ServerRegistry
    let store: Store
    let dir: URL
    let backend: FlakyBackend
    let catalog: Catalog
    let built = Built()

    init(servers: [ServerDescriptor] = []) throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-\(UUID().uuidString)")
        store = try Store(paths: Paths(root: dir))
        try store.saveServers(servers)
        backend = FlakyBackend()
        catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        let built = built
        registry = ServerRegistry(
            store: store, secrets: backend, catalog: catalog,
            http: HTTPClient.stubbed { _ in (404, [:], Data()) },
            makeProvider: { d, token, _ in
                if built.fail.withLock({ $0 }) { throw FlickError.storage("no identity") }
                built.record(d, token)
                return FakeProvider(descriptor: d)
            }
        )
    }

    /// Makes `servers.json` impossible to write (a read-only folder) while `body` runs.
    @discardableResult
    func withReadOnlyFolder<T>(_ body: () async throws -> T) async rethrows -> T {
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        return try await body()
    }
}

private func descriptor(_ name: String, remote: String? = nil, user: String = "u1", disabled: Bool = false) -> ServerDescriptor {
    var d = FakeProvider.makeDescriptor(name: name)
    d.remoteID = remote ?? name
    d.user = UserProfile(id: user, name: "Kid")
    d.disabled = disabled
    return d
}

@MainActor @Suite struct ServerRegistryTests {
    @Test func registeringTheSameUserTwiceKeepsOneConnection() async throws {
        let rig = try Rig()
        let first = try await rig.registry.register(descriptor("A", remote: "r1"), token: "t1")
        let second = try await rig.registry.register(descriptor("A2", remote: "r1"), token: "t2")
        #expect(second.id == first.id, "the stored connection's id survives a new sign-in")
        #expect(rig.registry.entries.count == 1)
        #expect(rig.registry.entries[0].server.name == "A2")
        #expect(rig.store.loadServers().count == 1)
        #expect(try Secrets.loadToken(for: first.id, in: rig.backend) == "t2")
        #expect(await rig.catalog.providers.count == 1)

        // Another user on the same server is another connection.
        _ = try await rig.registry.register(descriptor("A", remote: "r1", user: "u2"), token: "t3")
        #expect(rig.registry.entries.count == 2)
    }

    @Test func disabledServersAreListedButNotLoaded() async throws {
        let on = descriptor("on")
        let off = descriptor("off", disabled: true)
        let rig = try Rig(servers: [on, off])
        try Secrets.storeToken("a", for: on.id, in: rig.backend)
        try Secrets.storeToken("b", for: off.id, in: rig.backend)
        await rig.registry.restore()

        #expect(rig.registry.entries.map(\.server.name) == ["on", "off"])
        #expect(rig.registry.entries.map(\.connected) == [true, false])
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [on.id])

        try await rig.registry.setEnabled(off.id, true)
        #expect(rig.registry.entries.map(\.connected) == [true, true])
        #expect(rig.store.loadServers().map(\.disabled) == [false, false])
        #expect(rig.built.all.contains { $0.0 == off.id && $0.1 == "b" })

        try await rig.registry.setEnabled(on.id, false)
        #expect(rig.registry.entries.map(\.connected) == [false, true])
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [off.id])
        #expect(try Secrets.loadToken(for: on.id, in: rig.backend) == "a", "turning off keeps the token")
    }

    @Test func removingAServerDeletesItsToken() async throws {
        let rig = try Rig()
        let d = try await rig.registry.register(descriptor("A"), token: "secret")
        #expect(try Secrets.loadToken(for: d.id, in: rig.backend) == "secret")
        try await rig.registry.remove(d.id)
        #expect(try Secrets.loadToken(for: d.id, in: rig.backend) == nil)
        #expect(rig.registry.entries.isEmpty)
        #expect(rig.store.loadServers().isEmpty)
        #expect(await rig.catalog.providers.isEmpty)
    }

    @Test func restoreLoadsEveryEnabledServerWithItsToken() async throws {
        let a = descriptor("A"), b = descriptor("B"), noToken = descriptor("C")
        let rig = try Rig(servers: [a, b, noToken])
        try Secrets.storeToken("ta", for: a.id, in: rig.backend)
        try Secrets.storeToken("tb", for: b.id, in: rig.backend)
        await rig.registry.restore()

        #expect(Dictionary(uniqueKeysWithValues: rig.built.all) == [a.id: "ta", b.id: "tb"])
        #expect(await rig.catalog.providers.count == 2)
        #expect(rig.registry.entries.map(\.connected) == [true, true, false], "a missing token is listed as needing sign-in")
    }

    @Test func anAddressIsStoredWithoutCredentials() async throws {
        let rig = try Rig()
        var d = descriptor("A")
        d.baseURL = URL(string: "https://kid:hunter2@a.example/")!
        d.alternateURLs = [URL(string: "http://kid:hunter2@10.0.0.2:8096/")!]
        let saved = try await rig.registry.register(d, token: "t")
        #expect(saved.baseURL.absoluteString == "https://a.example/")
        #expect(rig.store.loadServers().first?.alternateURLs.map(\.absoluteString) == ["http://10.0.0.2:8096/"])
    }

    @Test func restoreMarksTheRegistryRestored() async throws {
        let rig = try Rig(servers: [descriptor("A")])
        #expect(!rig.registry.restored)
        await rig.registry.restore()
        #expect(rig.registry.restored)
    }

    @Test func onlyLoadableConnectionsLoadAndMembersFilterTheList() async throws {
        let a = descriptor("A"), b = descriptor("B")
        let rig = try Rig(servers: [a, b])
        try Secrets.storeToken("a", for: a.id, in: rig.backend)
        try Secrets.storeToken("b", for: b.id, in: rig.backend)
        rig.registry.setLoadable { $0.id == a.id }
        rig.registry.setMembers { $0.id == b.id }
        await rig.registry.restore()
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [a.id])

        try await rig.registry.setEnabled(b.id, true)
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [a.id], "turning on does not load what may not load")
        let c = try await rig.registry.register(descriptor("C"), token: "c")
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [a.id])
        #expect(rig.registry.entries.map(\.connected) == [true, false, false])

        #expect(rig.registry.entries(all: false).map(\.server.id) == [b.id])
        #expect(rig.registry.entries(all: true).map(\.server.id) == [a.id, b.id, c.id])
    }

    @Test func overlappingRestoresEndWithTheLastOne() async throws {
        let a = descriptor("A"), b = descriptor("B")
        let rig = try Rig(servers: [a, b])
        try Secrets.storeToken("a", for: a.id, in: rig.backend)
        try Secrets.storeToken("b", for: b.id, in: rig.backend)
        rig.registry.setLoadable { $0.id == a.id }
        let early = Task { @MainActor in await rig.registry.restore() }
        // The first restore is on its way when the filter changes.
        await Task.yield()
        rig.registry.setLoadable { $0.id == b.id }
        let late = Task { @MainActor in await rig.registry.restore() }
        await early.value
        await late.value
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [b.id])
        #expect(rig.registry.entries.map(\.connected) == [false, true])
    }

    // MARK: Failure paths: `entries` always says what the catalogue holds.

    @Test func aProviderThatCannotBeBuiltIsListedAsNotConnected() async throws {
        let rig = try Rig()
        rig.built.fail.withLock { $0 = true }
        await #expect(throws: FlickError.self) { try await rig.registry.register(descriptor("A"), token: "t") }
        #expect(rig.registry.entries.map(\.server.name) == ["A"], "saved, so listed")
        #expect(rig.registry.entries.map(\.connected) == [false])
        #expect(await rig.catalog.providers.isEmpty)
    }

    @Test func aTokenThatCannotBeDeletedLeavesTheServerAsItWas() async throws {
        let rig = try Rig()
        let d = try await rig.registry.register(descriptor("A"), token: "t")
        rig.backend.failRemove.withLock { $0 = true }
        await #expect(throws: FlickError.self) { try await rig.registry.remove(d.id) }
        #expect(rig.registry.entries.map(\.connected) == [true])
        #expect(await rig.catalog.providers.map(\.descriptor.id) == [d.id], "still loaded, as listed")
        #expect(rig.store.loadServers().map(\.id) == [d.id])
    }

    @Test func aRemovalThatCannotBeSavedKeepsTheListAndTheCatalogueInStep() async throws {
        let rig = try Rig()
        let d = try await rig.registry.register(descriptor("A"), token: "t")
        await rig.withReadOnlyFolder {
            await #expect(throws: (any Error).self) { try await rig.registry.remove(d.id) }
        }
        let loaded = await rig.catalog.providers.map(\.descriptor.id)
        #expect(rig.registry.entries.map(\.connected) == [loaded.contains(d.id)])
        #expect(rig.store.loadServers().map(\.id) == [d.id])
    }

    @Test func aServerTurnedOnThatCannotBeBuiltIsListedAsNotConnected() async throws {
        let off = descriptor("off", disabled: true)
        let rig = try Rig(servers: [off])
        try Secrets.storeToken("t", for: off.id, in: rig.backend)
        await rig.registry.restore()
        rig.built.fail.withLock { $0 = true }
        await #expect(throws: FlickError.self) { try await rig.registry.setEnabled(off.id, true) }
        #expect(rig.registry.entries.map(\.server.disabled) == [false], "saved as on")
        #expect(rig.registry.entries.map(\.connected) == [false])
    }

    @Test func enablingAnUnknownServerFails() async throws {
        let rig = try Rig()
        await #expect(throws: FlickError.self) { try await rig.registry.setEnabled(ServerID(), true) }
    }

    @Test func refreshStatusReportsTheProvidersStatus() async throws {
        let rig = try Rig()
        let d = try await rig.registry.register(descriptor("A"), token: "t")
        #expect(rig.registry.entries[0].status == nil)
        await rig.registry.refreshStatus(d.id)
        #expect(rig.registry.entries[0].status == .unauthorized)
    }
}

private final class TimeoutLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [TimeInterval] = []
    func add(_ v: TimeInterval) { lock.lock(); values.append(v); lock.unlock() }
    var all: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return values }
}

@MainActor @Suite struct NetworkPolicyTests {
    @Test func changingNetworkSettingsRebuildsProvidersWithTheNewPolicy() async throws {
        let log = TimeoutLog()
        let store = try Store(paths: Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("flick-\(UUID().uuidString)")))
        let backend = MemoryBackend()
        let registry = ServerRegistry(
            store: store, secrets: backend, catalog: Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600),
            http: HTTPClient.stubbed { _ in (404, [:], Data()) },
            makeProvider: { d, _, http in
                log.add(http.configuration.timeoutIntervalForRequest)
                return FakeProvider(descriptor: d)
            }
        )
        _ = try await registry.register(descriptor("A"), token: "t")
        var network = NetworkSettings()
        network.timeoutSecs = 42
        await registry.apply(http: try HTTPClient(settings: network))
        #expect(registry.httpConfiguration.timeoutIntervalForRequest == 42)
        #expect(log.all.last == 42, "the reconnected provider got the new client")
        #expect(log.all.count == 2, "registered once, rebuilt once")
        #expect(registry.entries.first?.connected == true)
    }
}
