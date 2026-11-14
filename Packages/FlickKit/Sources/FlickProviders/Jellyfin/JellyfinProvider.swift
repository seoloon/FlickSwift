import Foundation
import FlickCore
import FlickNet

/// `MediaProvider` for Jellyfin (catalogue part; playback and admin arrive with
/// their chantiers). Port of `DESK/crates/providers/jellyfin/src/provider.rs`.
public final class JellyfinProvider: MediaProvider {
    /// Fields requested for list views: enough for cards and the hero, without
    /// the heavy `MediaSources`/`People` payloads.
    static let listFields = "Overview,Genres,ProviderIds,DateCreated,Taglines,ChildCount,RecursiveItemCount,PrimaryImageAspectRatio,Studios"
    static let imageTypes = "Primary,Backdrop,Thumb,Logo"

    typealias Query = [(String, String)]

    public let descriptor: ServerDescriptor
    private let http: HTTPClient
    private let identity: JellyfinIdentity
    private let token: String

    public init(descriptor: ServerDescriptor, http: HTTPClient, identity: JellyfinIdentity, token: String) {
        self.descriptor = descriptor
        self.http = http
        self.identity = identity
        self.token = token
    }

    public var kind: ProviderKind { .jellyfin }

    private var userID: String { descriptor.user.id }
    private var server: ServerID { descriptor.id }

    // MARK: Transport

    private func url(_ path: String, _ query: Query = []) -> URL {
        descriptor.baseURL.joining(path).appendingQuery(query)
    }

    private func request(_ method: String, _ path: String, _ query: Query = []) -> URLRequest {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        request.setValue(identity.header(token: token), forHTTPHeaderField: "Authorization")
        return request
    }

    private func get<T: Decodable>(_ path: String, _ query: Query = []) async throws(FlickError) -> T {
        try await http.json(for: request("GET", path, query))
    }

    private func sendEmpty(_ method: String, _ path: String, _ query: Query = []) async throws(FlickError) {
        _ = try await http.data(for: request(method, path, query))
    }

    /// `get` as a value, for requests whose failure a caller tolerates.
    private func attempt<T: Decodable & Sendable>(_ type: T.Type, _ path: String, _ query: Query = []) async -> Result<T, FlickError> {
        do { return .success(try await get(path, query)) } catch { return .failure(error) }
    }

    private var uid: (String, String) { ("userId", userID) }

    private var listQuery: Query {
        [uid, ("Fields", Self.listFields), ("EnableImageTypes", Self.imageTypes), ("ImageTypeLimit", "1")]
    }

    private func items(_ dtos: [BaseItemDto]) -> [MediaItem] {
        dtos.map { JellyfinMap.item(server: server, $0) }
    }

    private func checkServer(_ id: ItemRef) throws(FlickError) {
        guard id.server == server else {
            throw .invalid(FlickCode.srvForeignItem.tag("This title does not belong to \(descriptor.name). Reopen it from its own library."))
        }
    }

    /// The user's libraries, without their title counts.
    private func views() async throws(FlickError) -> [Library] {
        let r: QueryResult<BaseItemDto> = try await get("UserViews", [uid])
        return r.items.map { JellyfinMap.library(server: server, $0) }
    }

    /// Movies or series in a library, as its grid lists them. `nil` for
    /// other kinds of library, or when the server does not answer.
    private func titleCount(_ library: Library) async -> Int? {
        let type: String
        switch library.kind {
        case .movies: type = "Movie"
        case .shows: type = "Series"
        default: return nil
        }
        let q: Query = [uid, ("ParentId", library.id.key), ("IncludeItemTypes", type), ("Recursive", "true"), ("Limit", "0"), ("EnableTotalRecordCount", "true")]
        guard case .success(let r) = await attempt(QueryResult<BaseItemDto>.self, "Items", q) else { return nil }
        return r.totalRecordCount
    }

    private func latest(_ library: Library) async -> Result<[MediaItem], FlickError> {
        let q = listQuery + [("ParentId", library.id.key), ("Limit", "20")]
        switch await attempt([BaseItemDto].self, "Items/Latest", q) {
        case .success(let dtos): return .success(items(dtos))
        case .failure(let error): return .failure(error)
        }
    }

    private static func sortBy(_ s: SortBy) -> String {
        switch s {
        case .title: "SortName"
        case .dateAdded: "DateCreated,SortName"
        case .releaseDate: "PremiereDate,ProductionYear,SortName"
        case .rating: "CommunityRating,SortName"
        case .lastPlayed: "DatePlayed,SortName"
        case .random: "Random"
        }
    }

    /// Tags are stored as "<JellyfinType>/<tag>" by the mapper.
    private static func imageType(_ tag: String, _ kind: ImageKind) -> (type: String, tag: String) {
        if let slash = tag.firstIndex(of: "/") {
            return (String(tag[..<slash]), String(tag[tag.index(after: slash)...]))
        }
        let type = switch kind {
        case .poster: "Primary"
        case .backdrop: "Backdrop"
        case .thumb: "Thumb"
        case .logo: "Logo"
        case .banner: "Banner"
        }
        return (type, tag)
    }

    // MARK: MediaProvider

    public func status() async -> ServerStatus {
        let started = ContinuousClock.now
        do {
            _ = try await http.data(for: request("GET", "System/Info"))
            let elapsed = started.duration(to: .now)
            let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            return .online(latencyMs: ms, url: descriptor.baseURL)
        } catch .unauthorized {
            return .unauthorized
        } catch {
            return .unreachable(error: error.description)
        }
    }

    public func libraries() async throws -> [Library] {
        var libraries = try await views()
        let counts = await withTaskGroup(of: (Int, Int?).self) { group in
            for (i, library) in libraries.enumerated() {
                group.addTask { (i, await self.titleCount(library)) }
            }
            var counts = [Int?](repeating: nil, count: libraries.count)
            for await (i, count) in group { counts[i] = count }
            return counts
        }
        for i in libraries.indices { libraries[i].itemCount = counts[i] }
        return libraries
    }

    public func home() async throws -> [HomeRow] {
        let resumeQ = listQuery + [("Limit", "24"), ("MediaTypes", "Video")]
        let nextQ = listQuery + [("Limit", "24"), ("EnableResumable", "false")]
        async let resume = attempt(QueryResult<BaseItemDto>.self, "UserItems/Resume", resumeQ)
        async let nextUp = attempt(QueryResult<BaseItemDto>.self, "Shows/NextUp", nextQ)
        async let libs = attempt(QueryResult<BaseItemDto>.self, "UserViews", [uid])

        var rows: [HomeRow] = []
        if case .success(let r) = await resume, !r.items.isEmpty {
            rows.append(HomeRow(kind: .continueWatching, title: "Continue Watching", items: items(r.items)))
        }
        if case .success(let r) = await nextUp, !r.items.isEmpty {
            rows.append(HomeRow(kind: .nextUp, title: "Next Up", items: items(r.items)))
        }
        let views = try await libs.get().items.map { JellyfinMap.library(server: server, $0) }
        let shown = views.filter { $0.kind == .movies || $0.kind == .shows }
        // Recommendations ("Because you watched …") are real server data.
        let recQ: Query = [uid, ("categoryLimit", "1"), ("ItemLimit", "20"), ("Fields", Self.listFields), ("EnableImageTypes", Self.imageTypes)]
        let colQ = listQuery + [("IncludeItemTypes", "BoxSet"), ("Recursive", "true"), ("Limit", "20")]
        // Every remaining row at once: one round-trip of latency, not one per row.
        async let recs = attempt([Recommendation].self, "Movies/Recommendations", recQ)
        async let collections = attempt(QueryResult<BaseItemDto>.self, "Items", colQ)
        let latest = await withTaskGroup(of: (Int, Result<[MediaItem], FlickError>).self) { group in
            for (i, library) in shown.enumerated() {
                group.addTask { (i, await self.latest(library)) }
            }
            var results = [Result<[MediaItem], FlickError>?](repeating: nil, count: shown.count)
            for await (i, result) in group { results[i] = result }
            return results
        }
        for (library, result) in zip(shown, latest) {
            if case .success(let items)? = result, !items.isEmpty {
                rows.append(HomeRow(kind: .recentlyAdded(library: library.id), title: "Recently Added in \(library.name)", items: items))
            }
        }
        if case .success(let recs) = await recs, let rec = recs.first(where: { !$0.items.isEmpty }) {
            let title = rec.baselineItemName.map { "Because you watched \($0)" } ?? "Recommended"
            rows.append(HomeRow(kind: .recommended, title: title, items: items(rec.items)))
        }
        if case .success(let c) = await collections, !c.items.isEmpty {
            rows.append(HomeRow(kind: .collections, title: "Collections", items: items(c.items)))
        }
        return rows
    }

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        var q = listQuery
        q += [
            ("Recursive", "true"), ("StartIndex", String(query.start)), ("Limit", String(query.limit)),
            ("SortBy", Self.sortBy(query.sort)), ("SortOrder", query.order == .descending ? "Descending" : "Ascending"),
            ("EnableTotalRecordCount", "true"),
        ]
        if let parent = query.parent {
            try checkServer(parent)
            q.append(("ParentId", parent.key))
        }
        let types = query.kinds.compactMap(JellyfinMap.itemTypeName)
        if !types.isEmpty { q.append(("IncludeItemTypes", types.joined(separator: ","))) }
        let f = query.filter
        if !f.genres.isEmpty { q.append(("Genres", f.genres.joined(separator: "|"))) }
        if !f.years.isEmpty { q.append(("Years", f.years.map(String.init).joined(separator: ","))) }
        if let person = f.person { q.append(("PersonIds", person.key)) }
        if f.unplayedOnly { q.append(("IsPlayed", "false")) }
        if f.favoritesOnly { q.append(("IsFavorite", "true")) }
        let r: QueryResult<BaseItemDto> = try await get("Items", q)
        return Page(items: items(r.items), start: r.startIndex ?? query.start, total: r.totalRecordCount)
    }

    public func item(_ id: ItemRef) async throws -> MediaItem {
        try checkServer(id)
        let dto: BaseItemDto = try await get("Items/\(id.key)", [uid])
        return JellyfinMap.item(server: server, dto)
    }

    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] {
        try checkServer(id)
        var q = listQuery
        let path: String
        switch kind {
        case .playlist:
            // Playlists keep their curated order.
            path = "Playlists/\(id.key)/Items"
        case .series:
            q.append(("SortBy", "ParentIndexNumber,IndexNumber,SortName"))
            path = "Shows/\(id.key)/Seasons"
        default:
            q.append(("ParentId", id.key))
            q.append(("SortBy", kind == .collection ? "PremiereDate,SortName" : "ParentIndexNumber,IndexNumber,SortName"))
            path = "Items"
        }
        let r: QueryResult<BaseItemDto> = try await get(path, q)
        return items(r.items)
    }

    public func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        let q = listQuery + [("searchTerm", term), ("Recursive", "true"), ("IncludeItemTypes", "Movie,Series,Episode,BoxSet"), ("Limit", String(limit))]
        let r: QueryResult<BaseItemDto> = try await get("Items", q)
        return items(r.items)
    }

    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] {
        try checkServer(id)
        let r: QueryResult<BaseItemDto> = try await get("Items/\(id.key)/Similar", listQuery + [("Limit", String(limit))])
        return items(r.items)
    }

    public func genres(_ kind: ItemKind) async throws -> [String] {
        guard let type = JellyfinMap.itemTypeName(kind) else { return [] }
        let q: Query = [uid, ("IncludeItemTypes", type), ("Recursive", "true"), ("SortBy", "SortName")]
        let r: QueryResult<BaseItemDto> = try await get("Genres", q)
        return r.items.compactMap(\.name)
    }

    public func byGenre(_ query: GenreQuery) async throws -> [MediaItem] {
        guard let genre = TextRules.findGenre(query.genre, in: try await genres(query.kind)) else { return [] }
        let items = ItemQuery(
            parent: nil, kinds: [query.kind], filter: ItemFilter(genres: [genre]),
            sort: query.sort, order: query.order, start: query.start, limit: query.limit
        )
        return try await self.items(items).items
    }

    public func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent {
        let current = try await item(id)
        guard let series = current.episode?.series else { return Adjacent() }
        let q = listQuery + [("AdjacentTo", id.key)]
        let r: QueryResult<BaseItemDto> = try await get("Shows/\(series.key)/Episodes", q)
        guard let position = r.items.firstIndex(where: { $0.id == id.key }) else { return Adjacent() }
        func at(_ i: Int) -> MediaItem? { r.items.indices.contains(i) ? JellyfinMap.item(server: server, r.items[i]) : nil }
        return Adjacent(previous: at(position - 1), next: at(position + 1))
    }

    /// Intro/credits markers. Servers older than 10.10 have no segments API:
    /// no markers, not an error.
    public func markers(_ id: ItemRef) async throws -> [Marker] {
        try checkServer(id)
        do {
            let r: QueryResult<MediaSegmentDto> = try await get("MediaSegments/\(id.key)")
            return r.items.compactMap(JellyfinMap.marker)
        } catch .notFound {
            return []
        }
    }

    /// Intro providers (Cinema Mode, neXroll) answer here; a server without
    /// any returns an empty list.
    public func prerolls(_ id: ItemRef) async throws -> [ItemRef] {
        try checkServer(id)
        do {
            let r: QueryResult<BaseItemDto> = try await get("Users/\(userID)/Items/\(id.key)/Intros")
            return r.items.filter { $0.id != id.key }.map { ItemRef(server: server, key: $0.id) }
        } catch .notFound {
            return []
        }
    }

    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws {
        try checkServer(id)
        try await sendEmpty(played ? "POST" : "DELETE", "UserPlayedItems/\(id.key)", [uid])
    }

    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {
        try checkServer(id)
        try await sendEmpty(favorite ? "POST" : "DELETE", "UserFavoriteItems/\(id.key)", [uid])
    }

    public func person(_ id: ItemRef) async throws -> PersonInfo {
        try checkServer(id)
        let dto: BaseItemDto = try await get("Items/\(id.key)", [uid, ("Fields", "Overview,ProviderIds,ProductionLocations")])
        return PersonInfo(
            id: id,
            name: dto.name ?? "",
            overview: dto.overview.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            birth: JellyfinMap.parseDate(dto.premiereDate),
            death: JellyfinMap.parseDate(dto.endDate),
            birthplace: dto.productionLocations.first,
            image: dto.imageTags["Primary"].map { ImageRef(item: id, kind: .poster, tag: "Primary/\($0)", blurhash: nil) },
            externalIds: JellyfinMap.externalIds(dto)
        )
    }

    public func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] {
        let person: String
        if let hint, hint.server == server {
            person = hint.key
        } else {
            let found: QueryResult<BaseItemDto> = try await get("Persons", [uid, ("searchTerm", name), ("Limit", "20")])
            let key = TextRules.normalizeName(name)
            guard let match = found.items.first(where: { $0.name.map { TextRules.normalizeName($0) == key } ?? false }) else { return [] }
            person = match.id
        }
        let q = listQuery + [
            ("PersonIds", person), ("IncludeItemTypes", "Movie,Series"), ("Recursive", "true"),
            ("SortBy", "ProductionYear,SortName"), ("SortOrder", "Descending"),
        ]
        let r: QueryResult<BaseItemDto> = try await get("Items", q)
        return items(r.items)
    }

    public func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL {
        let (type, tag) = Self.imageType(image.tag, image.kind)
        var q: Query = [("tag", tag), ("quality", "90")]
        if let width = size.maxWidth { q.append(("maxWidth", String(width))) }
        return url("Items/\(image.item.key)/Images/\(type)", q)
    }

    public func authHeaders() -> [String: String] {
        ["Authorization": identity.header(token: token)]
    }
}

private struct Recommendation: Decodable, Sendable {
    var items: [BaseItemDto]
    var baselineItemName: String?

    enum CodingKeys: String, CodingKey { case items = "Items", baselineItemName = "BaselineItemName" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([BaseItemDto].self, forKey: .items) ?? []
        baselineItemName = try c.decodeIfPresent(String.self, forKey: .baselineItemName)
    }
}
