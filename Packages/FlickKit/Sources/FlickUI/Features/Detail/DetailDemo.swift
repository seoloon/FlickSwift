#if DEBUG
import SwiftUI
import FlickCore

/// Sample titles for debug builds started with `-FlickDemo`: a film with
/// everything a server can say about it, and a series with seasons.
/// `-FlickDemoDetail` opens the film, `-FlickDemoSeries` the series.
enum DetailDemo {
    static let seriesKey = "55"
    static let seasonKeys = ["301", "302", "303"]

    /// The "other server" the film is also on.
    static let living = ServerDescriptor(id: ServerID(), kind: .plex, name: "Living room", remoteID: "living",
                                         baseURL: URL(string: "https://example.invalid")!, user: UserProfile(id: "u", name: "Viewer"))
    static let home = ServerDescriptor(id: HomeDemo.server, kind: .jellyfin, name: ShowcaseCatalog.current?.server.name ?? "Seoflix", remoteID: "home",
                                       baseURL: URL(string: "https://example.invalid")!, user: UserProfile(id: "u", name: "Viewer"))
    static let servers = [home, living]

    /// What `-FlickDemoDetail` and `-FlickDemoSeries` open: the sample's
    /// film and series, or the showcase's (`ShowcaseCatalog.film`, `.show`).
    static var filmRef: ItemRef { ShowcaseCatalog.current?.film?.id ?? HomeDemo.ref(0) }
    static var seriesRef: ItemRef { ShowcaseCatalog.current?.show?.id ?? HomeDemo.ref(Int(seriesKey)!) }

    private static let cast: [Credit] = ([
        ("Amy Adams", .actor, "Louise Banks"), ("Jeremy Renner", .actor, "Ian Donnelly"), ("Forest Whitaker", .actor, "Colonel Weber"),
        ("Michael Stuhlbarg", .actor, "Agent Halpern"), ("Denis Villeneuve", .director, nil), ("Eric Heisserer", .writer, nil),
        ("Jóhann Jóhannsson", .composer, nil), ("Shawn Levy", .producer, nil),
    ] as [(String, PersonRole, String?)]).enumerated().map { i, c in Credit(person: ItemRef(server: HomeDemo.server, key: "p\(i)"), name: c.0, role: c.1, character: c.2) }

    private static let source = MediaSource(
        id: "a", name: "4K HDR", container: "mkv", sizeBytes: 38_000_000_000, bitrate: 41_000_000, durationMs: 7_000_000,
        video: [VideoStream(index: 0, codec: .hevc, width: 3840, height: 1608, bitDepth: 10, frameRate: 23.976, range: .hdr10, isDefault: true)],
        audio: [AudioStream(index: 1, codec: .trueHD, channels: 8, spatial: .dolbyAtmos, language: "English", isDefault: true),
                AudioStream(index: 2, codec: .ac3, channels: 6, language: "French")],
        subtitles: [SubtitleStream(index: 3, format: .srt, language: "English"), SubtitleStream(index: 4, format: .pgs, language: "French", forced: true)])
    private static let source2 = MediaSource(
        id: "b", name: "1080p", container: "mp4", bitrate: 9_000_000,
        video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 804, frameRate: 23.976, range: .sdr, isDefault: true)],
        audio: [AudioStream(index: 1, codec: .aac, channels: 2, language: "English", isDefault: true)])

    static func film() -> MediaItem {
        var item = HomeDemo.movie(0, position: 40 * 60_000)
        item.tagline = "Why are they here?"
        item.overview = item.overview.map { $0 + " As mankind teeters on the verge of global war, she races against time to find a way to communicate before it is too late, and learns that the answer may lie in how she understands time itself." }
        item.communityRating = 7.9
        item.credits = cast
        item.sources = [source, source2]
        item.alternates = [ItemRef(server: living.id, key: "9")]
        item.externalIds = ExternalIds(tmdb: "329865")
        return item
    }

    static func similar() -> [MediaItem] { (4..<10).map { HomeDemo.movie($0) } }

    static func series() -> MediaItem {
        MediaItem(id: HomeDemo.ref(55), kind: .series, title: "Severance",
                  overview: "Mark leads a team of office workers whose memories have been surgically divided between their work and personal lives. When a mysterious colleague appears outside of work, it begins a journey to discover the truth about their jobs.", year: 2022,
                  officialRating: "TV-MA", communityRating: 8.7, genres: ["Drama", "Mystery"], credits: cast, images: HomeDemo.images(55),
                  user: UserState(unplayedCount: 14), childCount: 3)
    }

    static func seasons() -> [MediaItem] {
        seasonKeys.enumerated().map { i, key in
            MediaItem(id: ItemRef(server: HomeDemo.server, key: key), kind: .season, title: "Season \(i + 1)",
                      user: UserState(unplayedCount: i == 0 ? 0 : 8 - i), episode: EpisodeInfo(seasonNumber: i + 1))
        }
    }

    static func episodes(season n: Int) -> [MediaItem] {
        (1...8).map { e in
            let key = 100 + n * 10 + e
            // The tvOS page shows the focused episode's overview under the row; elsewhere the demo stays as it was.
            #if os(tvOS)
            let overview: String? = "Season \(n), episode \(e): the team on the severed floor finds another clue about the work they do, and about who they are outside it."
            #else
            let overview: String? = nil
            #endif
            return MediaItem(id: HomeDemo.ref(key), kind: .episode, title: ["Good News About Hell", "Half Loop", "In Perpetuity", "The You You Are", "The Grim Barbarity of Optics",
                                                                            "Hide and Seek", "Defiant Jazz", "What's for Dinner?"][e - 1],
                             overview: overview,
                             year: 2021 + n, runtimeMs: (46 + e) * 60_000, genres: ["Drama"], images: HomeDemo.images(key),
                             user: UserState(played: n == 1, positionMs: n == 2 && e == 3 ? 20 * 60_000 : 0),
                             episode: EpisodeInfo(seriesTitle: "Severance", seasonNumber: n, episodeNumber: e))
        }
    }

    /// Every title whose artwork the sample needs.
    static var all: [MediaItem] { [film(), series()] + similar() + (1...3).flatMap { episodes(season: $0) } }

    @MainActor static func model(for id: ItemRef) -> DetailModel {
        if let showcase = ShowcaseCatalog.current, let item = showcase.items.first(where: { $0.id == id }) {
            // Similar: the other films sharing a genre (none for an episode, as in the sample).
            let similar = item.kind == .episode ? [] : showcase.movies.filter { $0.id != item.id && !Set($0.genres).isDisjoint(with: item.genres) }
            return DetailModel(item: item, seasons: showcase.seasons[item.id] ?? [], episodes: showcase.episodes, similar: similar,
                               servers: { [showcase.server] })
        }
        let servers: @MainActor () -> [ServerDescriptor] = { Self.servers }
        if id.key == seriesKey {
            let seasons = seasons()
            return DetailModel(item: series(), seasons: seasons,
                               episodes: Dictionary(uniqueKeysWithValues: seasons.enumerated().map { ($1.id, episodes(season: $0 + 1)) }),
                               similar: similar(), servers: servers)
        }
        if let n = Int(id.key), n >= 100, let item = (1...3).flatMap({ episodes(season: $0) }).first(where: { $0.id == id }) {
            return DetailModel(item: item, similar: [], servers: servers)
        }
        let key = Int(id.key) ?? 0
        var item = key == 0 ? film() : HomeDemo.movie(key)
        if key != 0 { item.credits = cast }
        return DetailModel(item: item, similar: similar(), servers: servers)
    }
}

/// `DetailView` over the sample, shown once its artwork is in the cache.
struct DetailDemoScreen: View {
    var id: ItemRef
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready { DetailView(model: DetailDemo.model(for: id)) } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: DetailDemo.all)
            ready = true
        }
    }
}
#endif
