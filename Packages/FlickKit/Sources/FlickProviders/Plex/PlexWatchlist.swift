import Foundation
import FlickCore
import FlickNet

/// The plex.tv Watchlist: the Plex side of Flick's favourites. It belongs to
/// a plex.tv account, not to a server; titles are matched to a server's
/// library by their `plex://` guid (see `PlexProvider.favorites`).
/// Port of `DESK/crates/providers/plex/src/watchlist.rs`.

public struct WatchlistEntry: Hashable, Sendable {
    /// `plex://movie/…`, `plex://show/…`
    public var guid: String
    public var title: String
}

/// Only what the Watchlist needs: Discover items differ from library items
/// (string tag ids, no media), so the library `PlexMetadata` is not reused.
private struct WatchlistPage: Decodable, Sendable {
    var totalSize: Int?
    @PlexList var metadata: [WatchlistItem]

    enum CodingKeys: String, CodingKey {
        case totalSize
        case metadata = "Metadata"
    }
}

private struct WatchlistItem: Decodable, Sendable {
    var guid: String?
    var title: String
}

public actor PlexWatchlist {
    public static let discoverURL = URL(string: "https://discover.provider.plex.tv/")!
    /// The Watchlist changes from other apps too; one minute keeps screens
    /// fast without hiding those changes for long.
    private static let cacheTTL = Duration.seconds(60)
    /// plex.tv answers 400 ("Invalid value provided for x-plex-container-size")
    /// to larger pages.
    private static let pageSize = 100
    /// A Watchlist longer than this is cut (favourites are capped lower anyway).
    private static let maxPages = 10

    private let http: HTTPClient
    private let identity: PlexIdentity
    /// plex.tv token of the account whose Watchlist this is.
    private let token: String
    /// Set when the token's owner is not known for sure: it is checked once
    /// against plex.tv before any use (a token whose owner is not recorded,
    /// e.g. from before per-user tokens were kept).
    private let expectedUser: String?
    private let discover: URL
    private let plexTV: URL
    private var ownerOK: Bool?
    private var cache: (at: ContinuousClock.Instant, entries: [WatchlistEntry])?
    /// One fetch at a time: concurrent screens share it.
    private var fetching: Task<Result<[WatchlistEntry], FlickError>, Never>?

    /// `discover` and `plexTV` are for tests: point them at stubs.
    public init(
        http: HTTPClient, identity: PlexIdentity, token: String, expectedUser: String? = nil,
        discover: URL = PlexWatchlist.discoverURL, plexTV: URL = PlexAuth.plexTV
    ) {
        self.http = http
        self.identity = identity
        self.token = token
        self.expectedUser = expectedUser
        self.discover = discover
        self.plexTV = plexTV
    }

    /// The Discover id of a Plex catalogue guid (`plex://movie/5d77…` → `5d77…`).
    public static func discoverKey(_ guid: String) -> String? {
        guard guid.hasPrefix("plex://") else { return nil }
        let key = guid.dropFirst("plex://".count).split(separator: "/", omittingEmptySubsequences: false).last
        return key.flatMap { $0.isEmpty ? nil : String($0) }
    }

    private func checkOwner() async throws(FlickError) {
        guard let expected = expectedUser else { return }
        let ok: Bool
        if let known = ownerOK {
            ok = known
        } else {
            let auth = PlexAuth(http: http, identity: identity, base: plexTV)
            ok = try await auth.account(token: token).userID == expected
            ownerOK = ok
        }
        guard ok else {
            throw .unsupported(FlickCode.srvWatchlistAccount.tag("The saved plex.tv sign-in belongs to another account than this server's. Sign in again with the right one."))
        }
    }

    private func cached() -> [WatchlistEntry]? {
        guard let cache, cache.at.duration(to: .now) < Self.cacheTTL else { return nil }
        return cache.entries
    }

    /// Titles on the Watchlist, most recently added first.
    public func entries() async throws(FlickError) -> [WatchlistEntry] {
        if let hit = cached() { return hit }
        if let running = fetching { return try await running.value.get() }
        let task = Task { await self.load() }
        fetching = task
        let result = await task.value
        fetching = nil
        return try result.get()
    }

    private func load() async -> Result<[WatchlistEntry], FlickError> {
        do {
            try await checkOwner()
            var entries: [WatchlistEntry] = []
            for n in 0..<Self.maxPages {
                let start = n * Self.pageSize
                let page = try await self.page(start)
                entries += page.metadata.compactMap { item in item.guid.map { WatchlistEntry(guid: $0, title: item.title) } }
                if page.metadata.isEmpty || start + Self.pageSize >= (page.totalSize ?? 0) { break }
            }
            cache = (.now, entries)
            return .success(entries)
        } catch {
            return .failure(error)
        }
    }

    private func request(_ method: String, _ path: String, _ query: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: discover.joining(path).appendingQuery(query))
        request.httpMethod = method
        identity.apply(to: &request, token: token)
        return request
    }

    private func page(_ start: Int) async throws(FlickError) -> WatchlistPage {
        let query = [("sort", "watchlistedAt:desc"), ("X-Plex-Container-Start", String(start)), ("X-Plex-Container-Size", String(Self.pageSize))]
        let page: PlexEnvelope<WatchlistPage> = try await http.json(for: request("GET", "library/sections/watchlist/all", query))
        return page.container
    }

    public func contains(_ guid: String) async throws(FlickError) -> Bool {
        try await entries().contains { $0.guid == guid }
    }

    /// Adds `guid` to the Watchlist (`on`) or removes it.
    public func set(_ guid: String, _ on: Bool) async throws(FlickError) {
        guard let key = Self.discoverKey(guid) else {
            throw .unsupported(FlickCode.srvPlexCatalogue.tag("This title is not in the Plex catalogue, so it cannot be added to the watchlist."))
        }
        try await checkOwner()
        let action = on ? "actions/addToWatchlist" : "actions/removeFromWatchlist"
        _ = try await http.data(for: request("PUT", action, [("ratingKey", key)]))
        cache = nil
    }
}
