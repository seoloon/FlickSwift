#if DEBUG
import Foundation
import OSLog
import FlickCore
import FlickCatalog
import FlickStorage

/// `-FlickShowcase <folder>` (debug builds, with the usual `-FlickDemo*`
/// flags): the demos show the showcase catalogue, free-licence films read
/// from `<folder>/catalog.json` with their real artwork from
/// `<folder>/art/<id>/{poster,backdrop,thumb}.jpg`, in place of the
/// generated sample (spec `2026-11-28-showcase-media-and-screenshots.md`
/// §3–4, format `docs/showcase/catalog.json`). A missing folder or a bad
/// file is logged and the demos keep their sample. Like every demo launch
/// it runs over a throwaway folder (`AppModel.launch`).
struct ShowcaseCatalog: Sendable {
    /// The second server some demos name (profiles' accounts).
    static let otherServer = "Living Room"

    let folder: URL
    let server: ServerDescriptor
    /// Films, series and episodes, in the file's order.
    let items: [MediaItem]
    /// A series' seasons, and a season's episodes in order.
    let seasons: [ItemRef: [MediaItem]]
    let episodes: [ItemRef: [MediaItem]]
    let rows: [HomeRow]
    let featured: [MediaItem]
    /// The first title with a `video`, and that file.
    let video: Video?
    let watchTogether: Watch?
    let profiles: [String]

    struct Video: Sendable {
        var item: MediaItem
        var file: URL
    }

    struct Watch: Decodable, Sendable {
        var room: String
        var participants: [String]
    }

    /// `catalog.json`: every field the app does not need may be missing, unknown ones are ignored.
    private struct File: Decodable {
        struct Server: Decodable {
            var name: String
            var kind: String?
        }
        struct Person: Decodable {
            var name: String
            var character: String?
            var job: String?
        }
        struct Item: Decodable {
            var id: String
            var kind: String
            var title: String
            var year: Int?
            var endYear: Int?
            var runtimeMin: Int?
            var genres: [String]?
            var tagline: String?
            var overview: String?
            var played: Bool?
            var positionMin: Int?
            var favorite: Bool?
            var cast: [Person]?
            var crew: [Person]?
            var video: String?
            /// An episode's series: that item's `id`.
            var series: String?
            var season: Int?
            var episode: Int?
        }
        struct Row: Decodable {
            var kind: String
            var title: String
            var items: [String]
        }
        var server: Server
        var items: [Item]
        var rows: [Row]?
        var featured: [String]?
        var watchTogether: Watch?
        var profiles: [String]?
    }

    private static let log = Logger(subsystem: "com.seoloon.flick", category: "demo")

    /// The launch's catalogue, read once (nil without `-FlickShowcase` or when unusable).
    static let current: ShowcaseCatalog? = load(ProcessInfo.processInfo.arguments)

    /// `-FlickShowcase <folder>`, the folder relative to the current directory unless absolute.
    static func load(_ args: [String]) -> ShowcaseCatalog? {
        guard let at = args.firstIndex(of: "-FlickShowcase") else { return nil }
        guard at + 1 < args.count else {
            log.error("-FlickShowcase needs a folder: the demos keep their sample")
            return nil
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let folder = URL(fileURLWithPath: args[at + 1], isDirectory: true, relativeTo: cwd).absoluteURL.standardizedFileURL
        do {
            let data = try Data(contentsOf: folder.appendingPathComponent("catalog.json"))
            return try ShowcaseCatalog(json: data, folder: folder, server: HomeDemo.server)
        } catch {
            log.error("showcase \(folder.path, privacy: .public) unusable, the demos keep their sample: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Builds everything from the file's bytes (no file read here: the tests call it).
    init(json: Data, folder: URL, server id: ServerID) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        self.folder = folder
        server = ServerDescriptor(id: id, kind: file.server.kind.flatMap(ProviderKind.init(rawValue:)) ?? .jellyfin, name: file.server.name,
                                  remoteID: "showcase", baseURL: URL(string: "https://example.invalid")!, user: UserProfile(id: "u", name: "Viewer"))
        let titles = Dictionary(file.items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        var built = file.items.map { ShowcaseCatalog.media($0, on: id, titles: titles) }

        // Seasons from the episodes' numbers; the series counts them.
        var seasons: [ItemRef: [MediaItem]] = [:]
        var episodes: [ItemRef: [MediaItem]] = [:]
        for i in built.indices where built[i].kind == .series {
            let series = built[i]
            let mine = built.filter { $0.kind == .episode && $0.episode?.series == series.id }
            var list: [MediaItem] = []
            for n in Set(mine.compactMap { $0.episode?.seasonNumber }).sorted() {
                let season = ShowcaseCatalog.season(of: series.id, n)
                let inSeason = mine.filter { $0.episode?.seasonNumber == n }.sorted { ($0.episode?.episodeNumber ?? 0) < ($1.episode?.episodeNumber ?? 0) }
                episodes[season] = inSeason
                list.append(MediaItem(id: season, kind: .season, title: "Season \(n)", images: series.images,
                                      user: UserState(unplayedCount: inSeason.filter { !$0.user.played }.count),
                                      episode: EpisodeInfo(series: series.id, seriesTitle: series.title, seasonNumber: n)))
            }
            seasons[series.id] = list
            built[i].childCount = list.count
            built[i].user.unplayedCount = mine.filter { !$0.user.played }.count
        }

        let byKey = Dictionary(built.map { ($0.id.key, $0) }, uniquingKeysWith: { first, _ in first })
        items = built
        self.seasons = seasons
        self.episodes = episodes
        rows = (file.rows ?? []).map { HomeRow(kind: ShowcaseCatalog.rowKind($0.kind), title: $0.title, items: $0.items.compactMap { byKey[$0] }) }
        featured = (file.featured ?? []).compactMap { byKey[$0] }
        video = file.items.first { $0.video != nil }.flatMap { entry in
            byKey[entry.id].map { Video(item: $0, file: folder.appendingPathComponent(entry.video!)) }
        }
        watchTogether = file.watchTogether
        profiles = file.profiles ?? []
    }

    private static func season(of series: ItemRef, _ n: Int) -> ItemRef {
        ItemRef(server: series.server, key: "\(series.key)-s\(n)")
    }

    private static func media(_ e: File.Item, on server: ServerID, titles: [String: String]) -> MediaItem {
        let id = ItemRef(server: server, key: e.id)
        let kind = ItemKind(rawValue: e.kind) ?? .other
        func person(_ name: String) -> ItemRef { ItemRef(server: server, key: "person-\(name)") }
        let cast = (e.cast ?? []).map { Credit(person: person($0.name), name: $0.name, role: .actor, character: $0.character) }
        let crew = (e.crew ?? []).map { p -> Credit in
            let role = p.job.flatMap { PersonRole(rawValue: $0.lowercased()) } ?? .other
            // A job without a role of its own is said in its place.
            return Credit(person: person(p.name), name: p.name, role: role, character: role == .other ? p.job : nil)
        }
        let series = e.series.map { ItemRef(server: server, key: $0) }
        // A tag per kind: the cache key hashes the item and the tag, not the kind.
        func image(_ k: ImageKind) -> ImageRef { ImageRef(item: id, kind: k, tag: "showcase-\(k.rawValue)") }
        return MediaItem(id: id, kind: kind, title: e.title, tagline: e.tagline, overview: e.overview, year: e.year,
                         runtimeMs: e.runtimeMin.map { $0 * 60_000 }, genres: e.genres ?? [], credits: cast + crew,
                         images: ImageSet(poster: image(.poster), backdrop: image(.backdrop), thumb: image(.thumb)),
                         user: UserState(played: e.played ?? false, positionMs: (e.positionMin ?? 0) * 60_000, favorite: e.favorite ?? false),
                         episode: kind == .episode
                             ? EpisodeInfo(series: series, seriesTitle: e.series.flatMap { titles[$0] },
                                           season: series.flatMap { s in e.season.map { season(of: s, $0) } },
                                           seasonNumber: e.season, episodeNumber: e.episode)
                             : nil)
    }

    private static func rowKind(_ kind: String) -> HomeRowKind {
        switch kind {
        case "continueWatching": .continueWatching
        case "nextUp": .nextUp
        case "recentlyAdded": .recentlyAdded(library: nil)
        case "recommended": .recommended
        case "popular": .popular
        default: .custom(key: kind)
        }
    }

    // MARK: What the demos take

    func item(_ key: String) -> MediaItem? { items.first { $0.id.key == key } }
    var movies: [MediaItem] { items.filter { $0.kind == .movie } }
    var shows: [MediaItem] { items.filter { $0.kind == .series } }
    /// What `-FlickDemoDetail` opens: the first film left part-way (Play / Resume), else the first film.
    var film: MediaItem? { movies.first { $0.user.positionMs > 0 } ?? movies.first }
    /// What `-FlickDemoSeries` opens.
    var show: MediaItem? { shows.first }

    var libraries: [ServerLibraries] {
        [ServerLibraries(server: server, libraries: [
            Library(id: ItemRef(server: server.id, key: "lib-movies"), name: "Movies", kind: .movies, itemCount: movies.count),
            Library(id: ItemRef(server: server.id, key: "lib-shows"), name: "TV Shows", kind: .shows, itemCount: shows.count),
        ])]
    }

    func items(in library: Library) -> [MediaItem] { library.kind == .shows ? shows : movies }

    /// The watch room's people (three at least: the first hosts, the second is you) and its title.
    var watchRoom: (names: [String], title: String)? {
        guard let watch = watchTogether, watch.participants.count >= 3 else { return nil }
        return (watch.participants, item(watch.room)?.title ?? watch.room)
    }

    /// The titles of the downloads sample: the films, the first episode second as in the sample.
    var downloadable: [MediaItem] {
        Array(movies.prefix(1)) + Array(items.filter { $0.kind == .episode }.prefix(1)) + Array(movies.dropFirst())
    }

    /// Writes the real artwork files into the image cache under every size
    /// the app asks for, as `HomeDemo.seed` does with its generated pictures.
    /// A missing file leaves that picture out; one already there is kept.
    func seed(_ cache: ImageCache) async {
        for ref in items.flatMap({ [$0.images.poster, $0.images.backdrop, $0.images.thumb] }).compactMap({ $0 }) {
            guard await cache.get(cacheKey(ref, size: .original)) == nil,
                  let data = artFiles(ref).lazy.compactMap({ try? Data(contentsOf: $0) }).first else { continue }
            for size in ImageSize.allCases { try? await cache.put(cacheKey(ref, size: size), data: data) }
        }
    }

    /// Where a picture may be, in order: the title's own file, then (an
    /// episode without pictures of its own) its series'; a thumb missing
    /// falls back on the backdrop.
    func artFiles(_ ref: ImageRef) -> [URL] {
        let keys = [ref.item.key] + (item(ref.item.key)?.episode?.series.map { [$0.key] } ?? [])
        let names = ref.kind == .thumb ? ["thumb", "backdrop"] : [ref.kind.rawValue]
        return keys.flatMap { key in names.map { folder.appendingPathComponent("art/\(key)/\($0).jpg") } }
    }
}
#endif
