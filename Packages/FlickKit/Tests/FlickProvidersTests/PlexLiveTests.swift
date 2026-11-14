import Foundation
import Testing
import FlickCore
import FlickNet
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/tests/live.rs`, against a real (unclaimed) Plex Media Server.
/// Skipped unless `FLICK_PLEX_URL` is set (optionally `FLICK_PLEX_TOKEN`); the three
/// plex.tv / hub checks also need `FLICK_PLEX_ACCOUNT_TOKEN` / `FLICK_PLEX_ACTOR`.
/// Playback, decision, timeline and admin steps of the Rust test arrive with chantiers 2 and 5.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FLICK_PLEX_URL"] != nil))
struct PlexLiveTests {
    private static let identity = PlexIdentity(version: "0.1.0", clientIdentifier: "flick-live-tests", deviceName: "ci", platform: "Windows")
    private static var env: [String: String] { ProcessInfo.processInfo.environment }

    private static func provider(token: String? = nil) throws -> PlexProvider {
        let text = try #require(env["FLICK_PLEX_URL"])
        let url = try #require(URL(string: text))
        let descriptor = ServerDescriptor(
            id: ServerID(), kind: .plex, name: "test-pms", remoteID: "", baseURL: url,
            user: UserProfile(id: "1", name: "owner", avatar: nil, isAdmin: true)
        )
        // Unclaimed server + allowed network: no token needed.
        return PlexProvider(descriptor: descriptor, http: try HTTPClient(settings: NetworkSettings()), identity: identity, token: token ?? env["FLICK_PLEX_TOKEN"] ?? "", owned: true)
    }

    @Test func catalogueBrowsingAndPlayedState() async throws {
        let p = try Self.provider()
        let libs = try await p.libraries()
        let movies = try #require(libs.first { $0.name == "Movies" }, "Movies section")
        let page = try await p.items(ItemQuery(parent: movies.id, kinds: [.movie], limit: 50))
        #expect(page.items.count == 8, "\(page.items.map(\.title))")

        let hdr = try #require(page.items.first { $0.title.contains("hdr10") })
        let detail = try await p.item(hdr.id)
        #expect(detail.sources[0].primaryVideo?.range == .hdr10)

        let long = try #require(page.items.first { $0.title.contains("long") })
        try await p.setPlayed(long.id, true)
        #expect(try await p.item(long.id).user.played)
        try await p.setPlayed(long.id, false)
        let favourite = await thrownError { try await p.setFavorite(long.id, true) }
        #expect(favourite != nil, "Plex favourites must be reported unsupported without a plex.tv sign-in")

        let rows = try await p.home()
        print("home:", rows.map { ($0.title, $0.items.count) })
        let hits = try await p.search("hevc", limit: 10)
        print("search:", hits.map(\.title))
        _ = try await p.markers(long.id)
    }

    /// Confirms the Plex Home endpoints and their JSON shape on a real account (`FLICK_PLEX_ACCOUNT_TOKEN`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_PLEX_ACCOUNT_TOKEN"] != nil))
    func homeUsersLive() async throws {
        let token = try #require(Self.env["FLICK_PLEX_ACCOUNT_TOKEN"])
        let auth = PlexAuth(http: try HTTPClient(settings: NetworkSettings()), identity: Self.identity)
        let members = try await auth.homeUsers(accountToken: token)
        for m in members { print(m.name, "uuid=\(m.uuid)", "protected=\(m.protected)", "admin=\(m.admin)") }
        #expect(!members.isEmpty, "an account is always a member of its own home")
    }

    /// Confirms the Watchlist endpoint and its JSON shape on a real account (`FLICK_PLEX_ACCOUNT_TOKEN`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_PLEX_ACCOUNT_TOKEN"] != nil))
    func watchlistLive() async throws {
        let token = try #require(Self.env["FLICK_PLEX_ACCOUNT_TOKEN"])
        let watchlist = PlexWatchlist(http: try HTTPClient(settings: NetworkSettings()), identity: Self.identity, token: token)
        for entry in try await watchlist.entries() { print(entry.title, "—", entry.guid) }
    }

    /// Confirms the actor search hubs on a real server (`FLICK_PLEX_ACTOR`, `FLICK_PLEX_TOKEN`). Nothing
    /// found while the actor is in the library: print the raw `hubs/search?query=` body and adapt `PlexHubTag`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_PLEX_ACTOR"] != nil))
    func actorSearchLive() async throws {
        let actor = try #require(Self.env["FLICK_PLEX_ACTOR"])
        for item in try await Self.provider().personItems(actor, hint: nil) { print(item.title, item.year as Any) }
    }
}
