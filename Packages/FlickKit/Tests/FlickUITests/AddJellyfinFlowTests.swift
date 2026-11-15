import Foundation
import Synchronization
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

private func json(_ object: Any, status: Int = 200) -> (Int, [String: String], Data) {
    (status, ["Content-Type": "application/json"], (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
}

private var publicInfo: [String: Any] { ["ServerName": "Seoflix", "Version": "10.10.3", "Id": "srv1", "ProductName": "Jellyfin Server"] }
private var authResult: [String: Any] { [
    "AccessToken": "tok", "ServerId": "srv1",
    "User": ["Id": "u1", "Name": "kid", "Policy": ["IsAdministrator": false]],
] }

/// A registry on a stubbed network, plus the stub to look at what was sent.
@MainActor
private struct Rig {
    let registry: ServerRegistry
    let session: StubSession
    let backend = MemoryBackend()
    var added = Counter()
    /// `Task.isCancelled` as seen by `onAdded`, i.e. while the server is being kept.
    let cancelledDuringFinish = Counter()

    init(_ handler: @escaping StubHandler) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-addjf-\(UUID().uuidString)")
        session = StubSession(handler)
        registry = ServerRegistry(
            store: try Store(paths: Paths(root: dir)), secrets: backend,
            catalog: Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600), http: session.client(),
            makeProvider: { d, _, _ in FakeProvider(descriptor: d) }
        )
    }

    func model() -> AddJellyfinModel {
        let (added, cancelled) = (added, cancelledDuringFinish)
        return AddJellyfinModel(registry: registry, pollInterval: .milliseconds(1), sleep: { try await Task.sleep(for: $0) },
                                onAdded: { added.bump(); if Task.isCancelled { cancelled.bump() } })
    }
}

@MainActor private final class Counter {
    private(set) var count = 0
    func bump() { count += 1 }
}

final class StubCounter: Sendable {
    private let state = Mutex(0)
    func bump() -> Int { state.withLock { $0 += 1; return $0 } }
}

/// Waits (briefly, in real time) until `condition` holds.
@MainActor private func eventually(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor @Suite struct AddJellyfinFlowTests {
    @Test func jellyfinFlowGoesFromAddressToCredentialsAfterProbe() async throws {
        let rig = try Rig { request in
            switch request.url?.path {
            case "/System/Info/Public": json(publicInfo)
            case "/Users/AuthenticateByName": json(authResult)
            default: (404, [:], Data())
            }
        }
        let model = rig.model()
        #expect(model.step == .address)
        model.address = "watch.example.com"
        await model.probe()
        #expect(model.step == .credentials(serverName: "Seoflix"))
        #expect(model.serverVersion == "10.10.3")
        #expect(model.error == nil)

        model.username = "kid"
        model.password = "pw"
        await model.login()
        #expect(model.step == .done)
        #expect(rig.registry.entries.map(\.server.name) == ["Seoflix"])
        #expect(rig.registry.entries.first?.connected == true)
        #expect(rig.added.count == 1, "the catalogue is reloaded once the server is added")
    }

    @Test func anUnreachableAddressStaysOnTheAddressWithTheMessage() async throws {
        let rig = try Rig { _ in throw URLError(.cannotConnectToHost) }
        let model = rig.model()
        model.address = "nowhere.test"
        await model.probe()
        #expect(model.step == .address)
        #expect(model.error?.contains("Flick could not reach the server.") == true)
        #expect(rig.registry.entries.isEmpty)
    }

    @Test func wrongPasswordShowsTheServerMessageAndStaysOnCredentials() async throws {
        let rig = try Rig { request in
            switch request.url?.path {
            case "/System/Info/Public": json(publicInfo)
            default: (401, [:], Data())
            }
        }
        let model = rig.model()
        model.address = "watch.example.com"
        await model.probe()
        model.username = "kid"
        model.password = "nope"
        await model.login()
        #expect(model.step == .credentials(serverName: "Seoflix"))
        #expect(model.error?.contains("The server did not accept the saved credentials.") == true)
        #expect(model.error?.contains("FLK-AUTH-001") == true, "the code is shown with the sentence")
        #expect(!model.isBusy)
        #expect(rig.registry.entries.isEmpty)
    }

    @Test func quickConnectShowsTheCodeThenAddsTheServerOnApproval() async throws {
        let polls = StubCounter()
        let rig = try Rig { request in
            switch request.url?.path {
            case "/System/Info/Public": return json(publicInfo)
            case "/QuickConnect/Initiate": return json(["Secret": "s", "Code": "123456", "Authenticated": false])
            case "/QuickConnect/Connect":
                let approved = request.url?.query?.contains("secret=s") == true && polls.bump() >= 3
                return json(["Secret": "s", "Code": "123456", "Authenticated": approved])
            case "/Users/AuthenticateWithQuickConnect": return json(authResult)
            default: return (404, [:], Data())
            }
        }
        let model = rig.model()
        model.address = "watch.example.com"
        await model.probe()
        await model.startQuickConnect()
        #expect(model.step == .quickConnect(code: "123456"))
        await eventually { model.step == .done }
        #expect(model.step == .done)
        #expect(rig.registry.entries.count == 1)
        #expect(rig.added.count == 1)
        #expect(rig.cancelledDuringFinish.count == 0, "the server is kept outside the cancelled poll")
    }

    @Test func quickConnectStopsPollingWhenCancelled() async throws {
        let rig = try Rig { request in
            switch request.url?.path {
            case "/System/Info/Public": json(publicInfo)
            case "/QuickConnect/Initiate": json(["Secret": "s", "Code": "123456", "Authenticated": false])
            case "/QuickConnect/Connect": json(["Secret": "s", "Code": "123456", "Authenticated": false])
            default: (404, [:], Data())
            }
        }
        func polls() -> Int { rig.session.requests.filter { $0.url?.path == "/QuickConnect/Connect" }.count }
        let model = rig.model()
        model.address = "watch.example.com"
        await model.probe()
        await model.startQuickConnect()
        await eventually { polls() >= 2 }
        #expect(polls() >= 2, "it asks the server again and again")

        model.cancelQuickConnect()
        #expect(model.step == .credentials(serverName: "Seoflix"))
        try await Task.sleep(for: .milliseconds(30))
        let frozen = polls()
        try await Task.sleep(for: .milliseconds(60))
        #expect(polls() == frozen, "no request after cancelling")
    }

    @Test func aQuickConnectErrorStopsPollingAndReturnsToCredentials() async throws {
        let rig = try Rig { request in
            switch request.url?.path {
            case "/System/Info/Public": json(publicInfo)
            case "/QuickConnect/Initiate": json(["Secret": "s", "Code": "123456", "Authenticated": false])
            default: (500, [:], Data())
            }
        }
        let model = rig.model()
        model.address = "watch.example.com"
        await model.probe()
        await model.startQuickConnect()
        await eventually { model.step != .quickConnect(code: "123456") }
        #expect(model.step == .credentials(serverName: "Seoflix"))
        #expect(model.error?.contains("The server had a problem") == true)
    }

    @Test func quickConnectTurnedOffExplainsItself() async throws {
        let rig = try Rig { request in
            request.url?.path == "/System/Info/Public" ? json(publicInfo) : (401, [:], Data())
        }
        let model = rig.model()
        model.address = "watch.example.com"
        await model.probe()
        await model.startQuickConnect()
        #expect(model.step == .credentials(serverName: "Seoflix"))
        #expect(model.error?.contains("Quick Connect is turned off") == true)
    }
}

