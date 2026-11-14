import Foundation
import Testing
import FlickCore
import FlickNet
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/live.rs`, against a real server.
/// Skipped unless `FLICK_JELLYFIN_URL` is set (with `FLICK_JELLYFIN_USER` and
/// `FLICK_JELLYFIN_PASSWORD`). Read-only apart from the sign-in itself: the
/// playback/progress round trip of the Rust test arrives with chantier 2.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FLICK_JELLYFIN_URL"] != nil))
struct JellyfinLiveTests {
    private static let identity = JellyfinIdentity(device: "ci", deviceId: "flick-live-tests", version: "0.1.0")

    private static func provider() async throws -> JellyfinProvider {
        let env = ProcessInfo.processInfo.environment
        let url = try #require(env["FLICK_JELLYFIN_URL"])
        let user = try #require(env["FLICK_JELLYFIN_USER"])
        let password = try #require(env["FLICK_JELLYFIN_PASSWORD"])
        let http = try HTTPClient(settings: NetworkSettings())
        let auth = JellyfinAuth(http: http, identity: identity)
        let (base, _) = try await auth.probe(url)
        let session = try await auth.login(base: base, username: user, password: password)
        let descriptor = ServerDescriptor(
            id: ServerID(), kind: .jellyfin, name: session.serverName, remoteID: session.serverID, baseURL: base,
            version: session.version,
            user: UserProfile(id: session.userID, name: session.userName, avatar: nil, isAdmin: session.isAdmin)
        )
        return JellyfinProvider(descriptor: descriptor, http: http, identity: identity, token: session.token)
    }

    private static func movies(_ p: JellyfinProvider) async throws -> [MediaItem] {
        let page = try await p.items(ItemQuery(kinds: [.movie], limit: 50))
        return page.items
    }

    @Test func probeAndPublicUsers() async throws {
        let url = try #require(ProcessInfo.processInfo.environment["FLICK_JELLYFIN_URL"])
        let auth = JellyfinAuth(http: try HTTPClient(settings: NetworkSettings()), identity: Self.identity)
        let (base, info) = try await auth.probe(url)
        #expect(!info.id.isEmpty)
        _ = try await auth.publicUsers(base: base)
    }

    @Test func catalogueBrowsing() async throws {
        let p = try await Self.provider()
        let libs = try await p.libraries()
        #expect(!libs.isEmpty)
        guard case .online = await p.status() else { Issue.record("server should be online"); return }

        let movies = try await Self.movies(p)
        #expect(!movies.isEmpty)
        let first = try #require(movies.first)
        let detail = try await p.item(first.id)
        #expect(detail.title == first.title)
        #expect(!detail.sources.isEmpty, "detail fetch carries the technical sources")
        let genres = try await p.genres(.movie)
        if let genre = genres.first {
            _ = try await p.byGenre(GenreQuery(kind: .movie, genre: genre.uppercased(), limit: 5))
        }
        #expect(try await p.similar(first.id, limit: 5).count <= 5)
    }

    @Test func homeSearchAndImages() async throws {
        let p = try await Self.provider()
        let movies = try await Self.movies(p)
        let rows = try await p.home()
        #expect(!rows.isEmpty)
        let title = try #require(movies.first?.title.split(separator: " ").first.map(String.init))
        let hits = try await p.search(title, limit: 10)
        #expect(!hits.isEmpty)
        if let image = movies.compactMap(\.images.poster).first {
            let url = try p.imageURL(image, size: .card)
            #expect(url.absoluteString.contains("maxWidth=360"))
        }
        _ = try await p.markers(try #require(movies.first).id)
    }
}
