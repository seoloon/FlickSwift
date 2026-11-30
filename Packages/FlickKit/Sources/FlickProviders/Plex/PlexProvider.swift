import Foundation
import FlickCore
import FlickNet

/// `MediaProvider` for one Plex Media Server connection (catalogue part;
/// playback and admin arrive with their chantiers). Port of
/// `DESK/crates/providers/plex/src/provider.rs`.
///
/// Known platform constraints (documented, not worked around):
/// - remote playback of personal media requires Plex Pass or Remote Watch Pass
///   on the account or the server owner, surfaced as the server's decision text;
/// - no per-user favourites on library items: Flick's favourites use the
///   account's plex.tv Watchlist instead (`PlexWatchlist`), matched to the
///   library by guid.
public final class PlexProvider: MediaProvider {
    typealias Query = [(String, String)]

    /// Library filters that take a person's tag id.
    private static let personFilters = ["actor", "director", "writer"]
    /// Filmography queries in flight at once on one server.
    private static let personQueryConcurrency = 6
    /// Watchlist titles looked up in the library at once.
    private static let favoriteLookupConcurrency = 8

    public let descriptor: ServerDescriptor
    private let http: HTTPClient
    private let identity: PlexIdentity
    /// Server access token (from plex.tv resources), not the account token.
    private let token: String
    /// Whether the signed-in account owns the server (admin surface, chantier 5).
    let owned: Bool
    /// The user's plex.tv Watchlist, when a plex.tv sign-in is known.
    private let watchlist: PlexWatchlist?
    private let sectionLists = ShortCache<ItemKind, [String]>()
    private let genreTags = ShortCache<String, [(id: String, title: String)]>()

    public init(descriptor: ServerDescriptor, http: HTTPClient, identity: PlexIdentity, token: String, owned: Bool, watchlist: PlexWatchlist? = nil) {
        self.descriptor = descriptor
        self.http = http
        self.identity = identity
        self.token = token
        self.owned = owned
        self.watchlist = watchlist
    }

    public var kind: ProviderKind { .plex }

    var server: ServerID { descriptor.id }

    // MARK: Transport

    func url(_ path: String, _ query: Query = []) -> URL {
        return descriptor.baseURL.joining(path).appendingQuery(query)
    }

    private func request(_ method: String, _ path: String, _ query: Query = []) -> URLRequest {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        identity.apply(to: &request, token: token)
        return request
    }

    func get<T: Decodable>(_ path: String, _ query: Query = []) async throws(FlickError) -> T {
        try await http.json(for: request("GET", path, query))
    }

    private func container(_ path: String, _ query: Query = []) async throws(FlickError) -> PlexContainer {
        let envelope: PlexEnvelope<PlexContainer> = try await get(path, query)
        return envelope.container
    }

    func sendEmpty(_ method: String, _ path: String, _ query: Query = []) async throws(FlickError) {
        _ = try await http.data(for: request(method, path, query))
    }

    private func mapItems(_ m: [PlexMetadata]) -> [MediaItem] {
        m.map { PlexMap.item(server: server, $0) }
    }

    func checkServer(_ id: ItemRef) throws(FlickError) {
        guard id.server == server else {
            throw .invalid(FlickCode.srvForeignItem.tag("This title does not belong to \(descriptor.name). Reopen it from its own library."))
        }
    }

    func metadata(_ key: String) async throws(FlickError) -> PlexMetadata {
        let c = try await container("library/metadata/\(key)", [("includeMarkers", "1"), ("includeGuids", "1")])
        guard let first = c.metadata.first else {
            throw .notFound(FlickCode.srvPlexItem.tag("The Plex server no longer has this title. Refresh the library."))
        }
        return first
    }

    // MARK: Lookups

    /// The actor tag id of `name` on this server (its search hubs).
    private func actorID(_ name: String) async throws(FlickError) -> Int? {
        let c = try await container("hubs/search", [("query", name), ("limit", "10")])
        let key = TextRules.normalizeName(name)
        func same(_ candidate: String) -> Bool { TextRules.normalizeName(candidate) == key }
        for hub in c.hubs where Self.isPeopleHub(hub) {
            let tagged = hub.directories.first { $0.tag.map(same) ?? false }.flatMap(\.id)
            if let id = tagged ?? hub.metadata.first(where: { same($0.title) }).flatMap({ Int($0.ratingKey) }) {
                return id
            }
        }
        return nil
    }

    /// A search hub listing people, however the server labels it.
    private static func isPeopleHub(_ hub: PlexHub) -> Bool {
        func people(_ s: String) -> Bool { ["actor", "director", "writer", "person", "people"].contains(s) }
        return hub.type.map(people) ?? false || hub.hubIdentifier.map { $0.split(separator: ".").contains { people(String($0)) } } ?? false
    }

    /// This server's copy of a Plex catalogue title, if its libraries have it.
    private func byGuid(_ guid: String) async throws(FlickError) -> PlexMetadata? {
        try await container("library/all", [("guid", guid)]).metadata.first
    }

    /// Ids of the library sections holding movies (or series). Kept a
    /// minute, like each section's genres: every genre tile asks for them.
    private func sections(_ kind: ItemKind) async throws(FlickError) -> [String] {
        let wanted: LibraryKind
        switch kind {
        case .movie: wanted = .movies
        case .series: wanted = .shows
        default: return []
        }
        return try await sectionLists.value(kind) { () async throws(FlickError) -> [String] in
            try await self.libraries().filter { $0.kind == wanted }.compactMap(\.id.key.sectionKey)
        }
    }

    /// `(tag id, name)` of every genre of a section.
    private func sectionGenres(_ section: String) async throws(FlickError) -> [(id: String, title: String)] {
        try await genreTags.value(section) { () async throws(FlickError) -> [(id: String, title: String)] in
            try await self.container("library/sections/\(section)/genre").directories.map { ($0.key, $0.title) }
        }
    }

    private static func sort(_ s: SortBy, _ o: FlickCore.SortOrder) -> String {
        let field: String
        switch s {
        case .title: field = "titleSort"
        case .dateAdded: field = "addedAt"
        case .releaseDate: field = "originallyAvailableAt"
        case .rating: field = "audienceRating"
        case .lastPlayed: field = "lastViewedAt"
        case .random: return "random"
        }
        return "\(field):\(o == .descending ? "desc" : "asc")"
    }

    private static func hubKind(_ identifier: String?) -> HomeRowKind {
        let id = identifier ?? ""
        if id.hasSuffix(".continue") || id == "continueWatching" {
            return .continueWatching
        } else if id.hasSuffix(".ondeck") {
            return .nextUp
        } else if id.hasSuffix(".recent") || id.contains("recentlyAdded") {
            return .recentlyAdded(library: nil)
        } else if id.contains("playlists") {
            return .playlists
        }
        return .custom(key: id)
    }

    private var noWatchlist: FlickError {
        .unsupported(FlickCode.authPlexAccount.tag("Favourites need a plex.tv sign-in for this account: sign in from Settings › Servers."))
    }

    // MARK: MediaProvider

    public func status() async -> ServerStatus {
        let started = ContinuousClock.now
        do {
            _ = try await container("identity")
            return .online(latencyMs: started.millisecondsElapsed, url: descriptor.baseURL)
        } catch .unauthorized {
            return .unauthorized
        } catch {
            return .unreachable(error: error.description)
        }
    }

    public func libraries() async throws(FlickError) -> [Library] {
        try await container("library/sections").directories.map { PlexMap.library(server: server, $0) }
    }

    public func home() async throws -> [HomeRow] {
        let c = try await container("hubs", [("count", "20"), ("includeGuids", "1")])
        return c.hubs.filter { !$0.metadata.isEmpty }.map {
            HomeRow(kind: Self.hubKind($0.hubIdentifier), title: $0.title, items: mapItems($0.metadata))
        }
    }

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        var q: Query = [
            ("sort", Self.sort(query.sort, query.order)),
            ("X-Plex-Container-Start", String(query.start)),
            ("X-Plex-Container-Size", String(query.limit)),
            ("includeGuids", "1"),
        ]
        if let type = query.kinds.lazy.compactMap(PlexMap.typeNumber).first { q.append(("type", String(type))) }
        let f = query.filter
        if f.unplayedOnly { q.append(("unwatched", "1")) }
        if !f.years.isEmpty { q.append(("year", f.years.map(String.init).joined(separator: ","))) }
        if !f.genres.isEmpty { q.append(("genre", f.genres.joined(separator: ","))) }
        if let person = f.person { q.append(("actor", person.key)) }
        if f.favoritesOnly {
            throw FlickError.unsupported(FlickCode.srvUnsupported.tag("Plex has no favourites: use the watchlist."))
        }
        let path: String
        if let parent = query.parent {
            try checkServer(parent)
            if parent.key.hasPrefix("section:") {
                path = "library/sections/\(parent.key.dropFirst("section:".count))/all"
            } else {
                path = "library/metadata/\(parent.key)/children"
            }
        } else {
            path = "library/all"
        }
        let c = try await container(path, q)
        return Page(items: mapItems(c.metadata), start: c.offset ?? query.start, total: c.totalSize ?? c.size)
    }

    public func item(_ id: ItemRef) async throws -> MediaItem {
        try checkServer(id)
        let m = try await metadata(id.key)
        var item = PlexMap.item(server: server, m)
        // The heart on the detail page shows Watchlist membership; the
        // detail still loads when plex.tv does not answer.
        if let watchlist, let guid = m.guid {
            item.user.favorite = (try? await watchlist.contains(guid)) ?? false
        }
        return item
    }

    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] {
        try checkServer(id)
        let path = switch kind {
        case .collection: "library/collections/\(id.key)/children"
        case .playlist: "playlists/\(id.key)/items"
        default: "library/metadata/\(id.key)/children"
        }
        return mapItems(try await container(path, [("includeGuids", "1")]).metadata)
    }

    public func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        let c = try await container("hubs/search", [("query", term), ("limit", String(limit))])
        let kept = c.hubs.filter { ["movie", "show", "episode", "collection"].contains($0.type ?? "") }
        return Array(kept.flatMap { mapItems($0.metadata) }.prefix(limit))
    }

    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] {
        try checkServer(id)
        return mapItems(try await container("library/metadata/\(id.key)/similar", [("count", String(limit))]).metadata)
    }

    public func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent {
        try checkServer(id)
        let m = try await metadata(id.key)
        guard let show = m.grandparentRatingKey else { return Adjacent() }
        // The season alone answers unless the episode opens or closes it (or
        // it cannot be read): only then is the whole show listed.
        if let season = m.parentRatingKey,
           let episodes = try? await container("library/metadata/\(season)/children").metadata,
           let position = episodes.firstIndex(where: { $0.ratingKey == id.key }),
           position > 0, position < episodes.count - 1 {
            return Adjacent(previous: PlexMap.item(server: server, episodes[position - 1]), next: PlexMap.item(server: server, episodes[position + 1]))
        }
        let leaves = try await container("library/metadata/\(show)/allLeaves").metadata
        guard let position = leaves.firstIndex(where: { $0.ratingKey == id.key }) else { return Adjacent() }
        func at(_ i: Int) -> MediaItem? { leaves.indices.contains(i) ? PlexMap.item(server: server, leaves[i]) : nil }
        return Adjacent(previous: at(position - 1), next: at(position + 1))
    }

    public func markers(_ id: ItemRef) async throws -> [Marker] {
        try checkServer(id)
        return PlexMap.markers(try await metadata(id.key))
    }

    /// Plex hands prerolls (neXroll, cinema trailers) out as the "extras
    /// prefix" of a play queue: whatever precedes the title is the prefix.
    public func prerolls(_ id: ItemRef) async throws -> [ItemRef] {
        try checkServer(id)
        struct Identity: Decodable, Sendable { var machineIdentifier: String }
        let machine = try await get("identity", []) as PlexEnvelope<Identity>
        let q: Query = [
            ("type", "video"),
            ("uri", "server://\(machine.container.machineIdentifier)/com.plexapp.plugins.library/library/metadata/\(id.key)"),
            ("continuous", "0"), ("repeat", "0"), ("shuffle", "0"), ("own", "1"), ("extrasPrefixCount", "5"),
        ]
        let queue: PlexEnvelope<PlexContainer> = try await http.json(for: request("POST", "playQueues", q))
        return queue.container.metadata.prefix { $0.ratingKey != id.key }.map { ItemRef(server: server, key: $0.ratingKey) }
    }

    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws {
        try checkServer(id)
        try await sendEmpty("GET", played ? ":/scrobble" : ":/unscrobble", [("identifier", "com.plexapp.plugins.library"), ("key", id.key)])
    }

    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {
        try checkServer(id)
        guard let watchlist else { throw noWatchlist }
        guard let guid = try await metadata(id.key).guid else {
            throw FlickError.unsupported(FlickCode.srvPlexCatalogue.tag("This title is not in the Plex catalogue, so it cannot be favourited."))
        }
        try await watchlist.set(guid, favorite)
    }

    public func genres(_ kind: ItemKind) async throws -> [String] {
        let sections = try await sections(kind)
        let listed = await orderedConcurrentMap(sections, limit: max(sections.count, 1)) { section in
            do throws(FlickError) { return Result<[(id: String, title: String)], FlickError>.success(try await self.sectionGenres(section)) } catch { return .failure(error) }
        }
        var names: [String] = []
        for genres in listed {
            for (_, title) in try genres.get() where TextRules.findGenre(title, in: names) == nil {
                names.append(title)
            }
        }
        return names
    }

    /// Plex filters by genre *tag id*, which is per library section: the name
    /// is resolved in each section of the right kind, then that section is asked.
    public func byGenre(_ query: GenreQuery) async throws -> [MediaItem] {
        guard let type = PlexMap.typeNumber(query.kind) else { return [] }
        let sections = try await sections(query.kind)
        // Every section at once; results (and the first failure) keep the sections' order.
        let pages = await orderedConcurrentMap(sections, limit: max(sections.count, 1)) { (section: String) async -> Result<[MediaItem], FlickError> in
            do throws(FlickError) {
                let genres = try await self.sectionGenres(section)
                guard let found = TextRules.findGenre(query.genre, in: genres.map(\.title)),
                      let tag = genres.first(where: { $0.title == found })?.id else { return .success([]) }
                let q: Query = [
                    ("type", String(type)), ("genre", tag), ("sort", Self.sort(query.sort, query.order)),
                    ("X-Plex-Container-Start", String(query.start)), ("X-Plex-Container-Size", String(query.limit)),
                    ("includeGuids", "1"),
                ]
                return .success(self.mapItems(try await self.container("library/sections/\(section)/all", q).metadata))
            } catch {
                return .failure(error)
            }
        }
        var out: [MediaItem] = []
        for page in pages { out += try page.get() }
        return out
    }

    public func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] {
        let own = hint.flatMap { $0.server == server ? Int($0.key) : nil }
        let found: Int?
        if let own { found = own } else { found = try await actorID(name) }
        guard let actor = found else { return [] }
        let sections = try await libraries()
            .filter { $0.kind == .movies || $0.kind == .shows }
            .compactMap(\.id.key.sectionKey)
        // Actors, directors and writers are separate tags: a person opened
        // from the crew is found under their own filter. The queries run a
        // few at a time, and their results keep their order, so the outcome is
        // the same as asking one after the other.
        let queries = sections.flatMap { section in Self.personFilters.map { (section, $0) } }
        let pages = await orderedConcurrentMap(queries, limit: Self.personQueryConcurrency) { (section, filter) in
            let q: Query = [(filter, String(actor)), ("includeGuids", "1")]
            do throws(FlickError) { return Result<PlexContainer, FlickError>.success(try await self.container("library/sections/\(section)/all", q)) } catch { return .failure(error) }
        }
        var out: [MediaItem] = []
        for page in pages {
            for item in mapItems(try page.get().metadata) where !out.contains(where: { $0.id == item.id }) {
                out.append(item)
            }
        }
        return out
    }

    /// Watchlist titles this server has, in Watchlist order (titles it
    /// does not have are left out).
    public func favorites(limit: Int) async throws -> [MediaItem] {
        guard let watchlist else { throw noWatchlist }
        let guids = try await watchlist.entries().prefix(max(limit, 0)).map(\.guid)
        let found = await orderedConcurrentMap(guids, limit: Self.favoriteLookupConcurrency) { guid in
            try? await self.byGuid(guid)
        }
        return found.compactMap { $0 }.map { m in
            var item = PlexMap.item(server: server, m)
            item.user.favorite = true
            return item
        }
    }

    public func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL {
        if size.maxWidth == nil, let absolute = plexAbsoluteURL(image.tag), Self.sameOrigin(absolute, descriptor.baseURL) {
            return absolute
        }
        if size.maxWidth == nil, plexAbsoluteURL(image.tag) == nil {
            return url(image.tag)
        }
        // Sized images, and original ones that live elsewhere (metadata agents),
        // go through the server: `authHeaders()` must only ever reach this server.
        let width = size.maxWidth ?? ImageSize.hero.maxWidth ?? 1920
        return url("photo/:/transcode", [
            ("url", image.tag), ("width", String(width)), ("height", String(width * 3 / 2)), ("minSize", "1"), ("upscale", "0"),
        ])
    }

    private static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func origin(_ u: URL) -> [String?] { [u.scheme?.lowercased(), u.host()?.lowercased(), String(u.port ?? (u.scheme == "https" ? 443 : 80))] }
        return origin(a) == origin(b)
    }

    public func authHeaders() -> [String: String] {
        identity.headers(token: token)
    }

    /// The same URL with `X-Plex-Token=`, for players that cannot send headers
    /// (AVPlayer, AirPlay receivers). `Redact.tokens` masks the key. A URL that
    /// already carries one is left alone.
    func tokenized(_ url: URL) -> URL {
        let present = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "X-Plex-Token" } ?? false
        return present ? url : url.appendingQuery([("X-Plex-Token", token)])
    }
}

private extension String {
    /// The section id of a library key (`section:3` → `3`).
    var sectionKey: String? {
        hasPrefix("section:") ? String(dropFirst("section:".count)) : nil
    }
}
