import Foundation
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

private func json(_ object: Any) -> (Int, [String: String], Data) {
    (200, ["Content-Type": "application/json"], (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
}

@MainActor private final class Opened {
    private(set) var urls: [URL] = []
    func open(_ url: URL) { urls.append(url) }
}

@MainActor @Suite struct AddPlexFlowTests {
    private func rig(approvedAfter: Int = 2, opensBrowser: Bool = true) throws -> (AddPlexModel, ServerRegistry, StubSession, Opened) {
        let polls = StubCounter()
        let session = StubSession { request in
            switch request.url?.path {
            case "/api/v2/pins": return json(["id": 7, "code": "ABCD"])
            case "/api/v2/pins/7":
                return json(polls.bump() >= approvedAfter ? ["id": 7, "code": "ABCD", "authToken": "acct"] : ["id": 7, "code": "ABCD"])
            case "/api/v2/user": return json(["id": 11, "uuid": "u11", "username": "kid", "title": "Kid"])
            case "/api/v2/resources":
                return json([
                    ["name": "Home PMS", "provides": "server", "clientIdentifier": "m1", "productVersion": "1.41.0",
                     "accessToken": "srv", "owned": true, "connections": [["uri": "https://pms.test:32400", "local": true, "relay": false]]],
                    ["name": "Far", "provides": "server", "clientIdentifier": "m2", "accessToken": "far", "owned": false,
                     "connections": [["uri": "https://far.test:32400"]]],
                ] as [[String: Any]])
            case "/identity": return request.url?.host == "far.test" ? (500, [:], Data()) : json(["MediaContainer": ["machineIdentifier": "m1"]])
            default: return (404, [:], Data())
            }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-addplex-\(UUID().uuidString)")
        let registry = ServerRegistry(
            store: try Store(paths: Paths(root: dir)), secrets: MemoryBackend(),
            catalog: Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600), http: session.client(),
            makeProvider: { d, _, _ in FakeProvider(descriptor: d) }
        )
        let opened = Opened()
        let model = AddPlexModel(registry: registry, opensBrowser: opensBrowser, pollInterval: .milliseconds(1), openURL: { opened.open($0) }, onAdded: {})
        return (model, registry, session, opened)
    }

    @MainActor private func eventually(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func plexShowsThePINOpensPlexTVThenOffersTheReachableServers() async throws {
        let (model, registry, _, opened) = try rig()
        await model.start()
        #expect(model.step == .waiting(code: "ABCD"))
        #expect(opened.urls.count == 1)
        #expect(opened.urls.first?.host == "app.plex.tv")
        await eventually { model.step == .choosing }
        #expect(model.step == .choosing)
        #expect(model.choices.map(\.name) == ["Home PMS", "Far"])
        #expect(model.picked == ["m1"], "only a server with a reachable address is ticked")
        model.toggle(model.choices[1])
        #expect(model.picked == ["m1"], "an unreachable server cannot be ticked")
        #expect(model.addTitle == "Add 1 Server")

        await model.add()
        #expect(model.step == .done)
        #expect(registry.entries.map(\.server.name) == ["Home PMS"])
    }

    @Test func tvOSFlowNeverOpensABrowser() async throws {
        let (model, _, session, opened) = try rig(opensBrowser: false)
        await model.start()
        #expect(model.step == .waiting(code: "ABCD"))
        model.reopenSignIn()
        #expect(opened.urls.isEmpty)
        let create = try #require(session.requests.first { $0.url?.path == "/api/v2/pins" })
        #expect(create.url?.query?.contains("strong") != true, "a short PIN")
        model.stop()
    }

    @Test func plexPollingStopsOnStop() async throws {
        let (model, _, session, _) = try rig(approvedAfter: 10_000)
        await model.start()
        func polls() -> Int { session.requests.filter { $0.url?.path == "/api/v2/pins/7" }.count }
        await eventually { polls() >= 2 }
        model.stop()
        try await Task.sleep(for: .milliseconds(30))
        let frozen = polls()
        try await Task.sleep(for: .milliseconds(60))
        #expect(polls() == frozen)
        #expect(model.step == .waiting(code: "ABCD"))
    }

    @Test func plexPollingStopsWhenTheModelGoesAway() async throws {
        var (model, _, session, _): (AddPlexModel?, ServerRegistry, StubSession, Opened) = try rig(approvedAfter: 10_000)
        await model?.start()
        model = nil
        try await Task.sleep(for: .milliseconds(30))
        let frozen = session.requests.count
        try await Task.sleep(for: .milliseconds(60))
        #expect(session.requests.count == frozen)
    }
}
