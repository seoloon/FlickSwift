import Foundation
import FlickCore
import FlickStorage

/// The only layer that knows there are several servers.
///
/// * Registry of live providers keyed by local `ServerID`.
/// * Fan-out with a per-server timeout: one slow or offline server never
///   blocks the Home screen; its failure is reported as a `ServerIssue`.
/// * Merging: rows of the same semantic kind are combined; the same title
///   present on several servers is shown once, with `alternates`.
/// * Metadata cache (TTL) in front of item reads; mutations invalidate.
public actor Catalog {
    /// Recently played titles read per server and kind, to find what to base recommendations on.
    private static let historyWindow = 40
    /// Watched titles that each get a "Because you watched" row.
    private static let recommendationSeeds = 3
    private static let similarPerSeed = 24

    private var registry: [any MediaProvider] = []
    /// The downloaded titles, as a library of their own (`LocalLibrary`). Always
    /// reachable by id; browsed (home, search…) only in offline mode, where it
    /// is the one provider asked.
    private var localProvider: (any MediaProvider)?
    private var offlineMode = false
    private let cache: MetadataCache
    private var ttlSecs: Int
    private let serverTimeout: Duration

    public init(cache: MetadataCache, ttlSecs: Int, serverTimeout: Duration = .seconds(8)) {
        self.cache = cache
        self.ttlSecs = ttlSecs
        self.serverTimeout = serverTimeout
    }

    public func setTTL(_ ttlSecs: Int) {
        self.ttlSecs = ttlSecs
    }

    // MARK: Providers

    public func add(_ provider: any MediaProvider) {
        let id = provider.descriptor.id
        registry.removeAll { $0.descriptor.id == id }
        registry.append(provider)
    }

    public func remove(_ id: ServerID) async {
        registry.removeAll { $0.descriptor.id == id }
        _ = try? await cache.invalidateServer(id.description)
    }

    /// Swaps the whole set of live providers (profile switch). The metadata
    /// cache is kept: it is keyed by connection, so the next profile's
    /// screens paint from it at once.
    public func replace(_ providers: [any MediaProvider]) {
        registry = providers
    }

    /// Registers the provider of downloaded titles.
    public func setLocal(_ provider: (any MediaProvider)?) {
        localProvider = provider
    }

    /// The provider of downloaded titles, whatever the mode.
    public var local: (any MediaProvider)? { localProvider }

    /// Offline mode: the servers are out of reach, so only downloaded titles are browsed.
    public func setOffline(_ offline: Bool) {
        offlineMode = offline
    }

    public var isOffline: Bool { offlineMode }

    /// The connected servers, whatever the mode.
    public var servers: [any MediaProvider] { registry }

    /// What is browsed: the servers, or in offline mode the downloads alone.
    public var providers: [any MediaProvider] {
        offlineMode ? (localProvider.map { [$0] } ?? []) : registry
    }

    /// The server, or the downloads, by id (whatever the mode).
    public func provider(_ id: ServerID) throws -> any MediaProvider {
        if let localProvider, localProvider.descriptor.id == id { return localProvider }
        guard let found = registry.first(where: { $0.descriptor.id == id }) else {
            throw FlickError.notFound(FlickCode.srvNotConnected.tag("This server is not connected right now. Reconnect it in Settings › Servers."))
        }
        return found
    }

    /// The server's playback side, for the player (`state.catalog.provider`
    /// in `DESK/app/src/commands/playback.rs`).
    public func playbackProvider(_ id: ServerID) throws -> any PlaybackProvider {
        guard let playback = try provider(id) as? any PlaybackProvider else {
            throw FlickError.unsupported(FlickCode.srvUnsupported.tag("This server cannot play titles in Flick."))
        }
        return playback
    }

    // MARK: Fan-out

    private struct Failed: Error { var message: String }

    /// Runs `body` with a deadline; on expiry reports "timed out".
    private static func withDeadline<T: Sendable>(_ timeout: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw Failed(message: "timed out")
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private static func describe(_ error: any Error) -> String {
        if let e = error as? FlickError { return e.message }
        if let e = error as? Failed { return e.message }
        return error.localizedDescription
    }

    /// Runs `body` on every provider concurrently with a timeout. Successes
    /// come back in provider order; each failure becomes an issue.
    private func fanOut<T: Sendable>(_ body: @escaping @Sendable (any MediaProvider) async throws -> T) async -> (ok: [(provider: any MediaProvider, value: T)], issues: [ServerIssue]) {
        let providers = self.providers
        let timeout = serverTimeout
        let results = await withTaskGroup(of: (Int, Result<T, any Error>).self) { group in
            for (index, p) in providers.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await Self.withDeadline(timeout) { try await body(p) }))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var all: [(Int, Result<T, any Error>)] = []
            for await r in group { all.append(r) }
            return all.sorted { $0.0 < $1.0 }
        }
        var ok: [(provider: any MediaProvider, value: T)] = []
        var issues: [ServerIssue] = []
        for (index, result) in results {
            let p = providers[index]
            switch result {
            case .success(let value): ok.append((p, value))
            case .failure(let error):
                issues.append(ServerIssue(server: p.descriptor.id, name: p.descriptor.name, error: Self.describe(error)))
            }
        }
        return (ok, issues)
    }

    /// A server without the feature has nothing to list: not an issue to report.
    private static func unsupportedAsEmpty<T>(_ body: () async throws -> [T]) async throws -> [T] {
        do { return try await body() } catch FlickError.unsupported { return [] }
    }

    // MARK: Aggregated reads

    public func home() async -> Aggregated<[HomeRow]> {
        let (results, issues) = await fanOut { try await $0.home() }
        let rows = Merge.mergeRows(results.map { ($0.provider.descriptor.name, $0.value) }, multi: results.count > 1)
        return Aggregated(data: rows, issues: issues)
    }

    public func libraries() async -> Aggregated<[ServerLibraries]> {
        let (results, issues) = await fanOut { try await $0.libraries() }
        return Aggregated(data: results.map { ServerLibraries(server: $0.provider.descriptor, libraries: $0.value) }, issues: issues)
    }

    /// Searches every server; the same title on several servers is merged.
    public func search(_ term: String, limit: Int) async -> Aggregated<[MediaItem]> {
        let (results, issues) = await fanOut { try await $0.search(term, limit: limit) }
        return Aggregated(data: Merge.dedupe(results.flatMap(\.value)), issues: issues)
    }

    /// Favourites of every server that has them; the same title on several
    /// servers is merged. A server without favourites (a Plex account with
    /// no plex.tv sign-in) is left out quietly: it is not unavailable.
    public func favorites(limit: Int) async -> Aggregated<[MediaItem]> {
        let (results, issues) = await fanOut { p in try await Self.unsupportedAsEmpty { try await p.favorites(limit: limit) } }
        return Aggregated(data: Merge.dedupe(results.flatMap(\.value)), issues: issues)
    }

    /// Genres of the movies (or series) of every server, merged by name.
    /// A server that cannot list genres is left out quietly.
    public func genres(_ kind: ItemKind) async -> Aggregated<[String]> {
        let (results, issues) = await fanOut { p in try await Self.unsupportedAsEmpty { try await p.genres(kind) } }
        return Aggregated(data: Merge.mergeGenres(results.map(\.value)), issues: issues)
    }

    /// Titles of one genre on every server; the same title on several servers
    /// is merged. Each server pages on its own, so `start`/`limit` apply per server.
    public func byGenre(_ query: GenreQuery) async -> Aggregated<[MediaItem]> {
        let (results, issues) = await fanOut { p in try await Self.unsupportedAsEmpty { try await p.byGenre(query) } }
        var all = results.flatMap(\.value)
        if query.sort == .title { Merge.sortByTitle(&all, order: query.order) }
        return Aggregated(data: Merge.dedupe(all), issues: issues)
    }

    /// What the person's own server knows about them (`nil` if it cannot say).
    public func person(_ id: ItemRef) async -> PersonInfo? {
        guard let provider = try? provider(id.server) else { return nil }
        return try? await provider.person(id)
    }

    /// A person's movies and series on every server; the same title on
    /// several servers is merged. Servers that cannot search people are
    /// left out quietly.
    public func personItems(_ name: String, hint: ItemRef?) async -> Aggregated<[MediaItem]> {
        let (results, issues) = await fanOut { p in try await Self.unsupportedAsEmpty { try await p.personItems(name, hint: hint) } }
        return Aggregated(data: Merge.dedupe(results.flatMap(\.value)), issues: issues)
    }

    /// "Because you watched …" rows built from what the person watched last:
    /// each server's own notion of similar titles, minus what is already seen.
    /// Empty when nothing was watched yet.
    public func recommendations() async -> Aggregated<[HomeRow]> {
        let window = Self.historyWindow
        let (history, issues) = await fanOut { p in
            var watched: [MediaItem] = []
            // Series are found through their episodes, which carry the play date.
            for kind in [ItemKind.movie, .episode] {
                let query = ItemQuery(kinds: [kind], sort: .lastPlayed, order: .descending, start: 0, limit: window)
                do {
                    watched.append(contentsOf: try await p.items(query).items)
                } catch FlickError.unsupported {
                    continue
                }
            }
            return watched
        }
        let seeds = Merge.recentSeeds(history.flatMap(\.value), count: Self.recommendationSeeds)
        let per = Self.similarPerSeed
        let timeout = serverTimeout
        let targets: [(Merge.Seed, (any MediaProvider)?)] = seeds.map { ($0, try? provider($0.id.server)) }
        let found = await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask {
                    guard let p = target.1 else { return (index, []) }
                    let similar = try? await Self.withDeadline(timeout) { try await p.similar(target.0.id, limit: per) }
                    return (index, similar ?? [])
                }
            }
            var all: [(Int, [MediaItem])] = []
            for await r in group { all.append(r) }
            return all.sorted { $0.0 < $1.0 }
        }
        let pairs = found.map { (targets[$0.0].0, $0.1) }
        return Aggregated(data: Merge.recommendationRows(pairs, perRow: per), issues: issues)
    }

    // MARK: Per-item reads

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        guard let parent = query.parent else {
            throw FlickError.invalid(FlickCode.srvNoParent.tag("Choose a library to browse."))
        }
        return try await provider(parent.server).items(query)
    }

    private static func itemKey(_ id: ItemRef) -> String {
        "\(id.server):item:\(id.key)"
    }

    /// Item detail with cache: fresh cache hits avoid a round-trip. Only for
    /// a live connection: the cache also holds other profiles' items.
    public func item(_ id: ItemRef) async throws -> MediaItem {
        let provider = try provider(id.server)
        let key = Self.itemKey(id)
        if let cached: Cached<MediaItem> = try? await cache.get(key), cached.fresh {
            return cached.value
        }
        let item = try await provider.item(id)
        try? await cache.put(server: id.server.description, key: key, value: item, ttlSecs: ttlSecs)
        return item
    }

    /// Cached copy regardless of freshness (for instant display before
    /// refresh), of a live connection only.
    public func cachedItem(_ id: ItemRef) async -> MediaItem? {
        guard (try? provider(id.server)) != nil else { return nil }
        let cached: Cached<MediaItem>? = try? await cache.get(Self.itemKey(id))
        return cached?.value
    }

    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] {
        try await provider(id.server).children(id, kind: kind)
    }

    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] {
        try await provider(id.server).similar(id, limit: limit)
    }

    public func adjacent(_ id: ItemRef) async throws -> Adjacent {
        try await provider(id.server).adjacentEpisodes(id)
    }

    // MARK: Writes

    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws {
        try await provider(id.server).setPlayed(id, played)
        await invalidateItem(id)
    }

    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {
        try await provider(id.server).setFavorite(id, favorite)
        await invalidateItem(id)
    }

    /// Called after playback reports too: resume points changed.
    public func invalidateItem(_ id: ItemRef) async {
        _ = try? await cache.invalidatePrefix(Self.itemKey(id))
    }
}
