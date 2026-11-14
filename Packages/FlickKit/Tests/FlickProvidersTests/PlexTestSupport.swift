import Foundation
import FlickCore
import FlickNet
import FlickTestSupport
@testable import FlickProviders

/// A provider, an auth client and a Watchlist wired to a stub, shared by the Plex tests.
/// (`Stub.json` / `Stub.empty` and the `URLRequest` helpers come from `JellyfinTestSupport.swift`.)
enum PlexStub {
    static let identity = PlexIdentity(version: "0", clientIdentifier: "test", deviceName: "test", platform: "Windows")
    static let base = URL(string: "http://pms.test/")!

    static func descriptor(id: ServerID = ServerID(), baseURL: URL = base) -> ServerDescriptor {
        ServerDescriptor(
            id: id, kind: .plex, name: "pms", remoteID: "pms", baseURL: baseURL,
            user: UserProfile(id: "11", name: "Antoine", avatar: nil, isAdmin: true)
        )
    }

    static func client(_ handler: @escaping StubHandler) -> (client: HTTPClient, session: StubSession) {
        HTTPClient.recordingStub(handler)
    }

    static func provider(
        client: HTTPClient, baseURL: URL = base, watchlist: PlexWatchlist? = nil
    ) -> PlexProvider {
        PlexProvider(descriptor: descriptor(baseURL: baseURL), http: client, identity: identity, token: "srv", owned: true, watchlist: watchlist)
    }

    static func provider(
        baseURL: URL = base, watchlist: PlexWatchlist? = nil, _ handler: @escaping StubHandler
    ) -> (provider: PlexProvider, session: StubSession) {
        let (client, session) = client(handler)
        return (provider(client: client, baseURL: baseURL, watchlist: watchlist), session)
    }

    static func auth(_ handler: @escaping StubHandler) -> (auth: PlexAuth, session: StubSession) {
        let (client, session) = client(handler)
        return (PlexAuth(http: client, identity: identity, base: base), session)
    }

    static func watchlist(client: HTTPClient, expectedUser: String? = nil) -> PlexWatchlist {
        PlexWatchlist(http: client, identity: identity, token: "acct", expectedUser: expectedUser, discover: base, plexTV: base)
    }
}

/// The error a call throws, if any (to check which case without `#expect(throws:)` matching on type only).
func thrownError<T>(_ body: () async throws -> T) async -> FlickError? {
    do {
        _ = try await body()
        return nil
    } catch {
        return error as? FlickError
    }
}
