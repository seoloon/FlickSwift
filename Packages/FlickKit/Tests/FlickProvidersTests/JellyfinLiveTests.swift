import Foundation
import Testing
import FlickCore
import FlickNet
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/live.rs`, against a real server.
/// Skipped unless `FLICK_JELLYFIN_URL` is set (with `FLICK_JELLYFIN_USER` and
/// `FLICK_JELLYFIN_PASSWORD`). Read-only apart from the sign-in itself; the
/// progress round trip only runs with `FLICK_LIVE_WRITE=1` (D18).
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

    /// First movie of the first library that has a playable source.
    private static func firstMovie(_ p: JellyfinProvider) async throws -> MediaItem {
        let libraries = try await p.libraries()
        let library = try #require(libraries.first { $0.kind == .movies } ?? libraries.first)
        let page = try await p.items(ItemQuery(parent: library.id, kinds: [.movie], limit: 5))
        return try #require(page.items.first)
    }

    private static let profile = ClientProfile(
        name: "Flick live", videoCodecs: [.h264, .hevc], audioCodecs: [.aac, .ac3, .eac3],
        containers: ["mkv", "mp4"], subtitleFormats: [.srt], maxWidth: 3840, maxHeight: 2160, maxAudioChannels: 6
    )

    @Test func livePlaybackInfoAndDirectStream() async throws {
        let p = try await Self.provider()
        let movie = try await Self.firstMovie(p)
        let info = try await p.playbackInfo(movie.id, profile: Self.profile)
        let offer = try #require(info.offers.first)
        let target = try await p.stream(StreamRequest(item: movie.id, sourceID: offer.source.id, playSessionID: info.playSessionID, delivery: .direct))
        // Bounded GET: one KiB, never the file.
        var request = URLRequest(url: target.tokenizedURL)
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let http = try HTTPClient(settings: NetworkSettings())
        let (data, response) = try await http.data(for: request, limit: 2048)
        #expect(response.statusCode == 206)
        #expect(data.count <= 1024)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLICK_LIVE_WRITE"] == "1"))
    func liveReportRoundTrip() async throws {
        let p = try await Self.provider()
        let movie = try await Self.firstMovie(p)
        let info = try await p.playbackInfo(movie.id, profile: Self.profile)
        let offer = try #require(info.offers.first)
        let original = try await p.item(movie.id).user.positionMs
        func report(_ kind: ReportKind, _ state: PlaybackState, _ position: Int) -> PlaybackReport {
            PlaybackReport(kind: kind, item: movie.id, sourceID: offer.source.id, playSessionID: info.playSessionID, state: state, positionMs: position, durationMs: offer.source.durationMs, delivery: .directPlay)
        }
        try await p.report(report(.start, .playing, 0))
        try await p.report(report(.progress, .playing, 5_000))
        try await p.report(report(.stop, .stopped, 5_000))
        // Put the original resume point back.
        try await p.report(report(.stop, .stopped, original))
    }
}
