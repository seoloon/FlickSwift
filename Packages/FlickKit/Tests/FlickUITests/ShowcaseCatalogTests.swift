#if DEBUG
import Testing
import Foundation
import FlickCore
import FlickStorage
@testable import FlickUI

/// `-FlickShowcase`: the catalogue in the real format (`docs/showcase/catalog.json`)
/// becomes the demos' titles, without a file or the network.
@Suite struct ShowcaseCatalogTests {
    private static let server = ServerID()
    private static let folder = URL(fileURLWithPath: "/showcase", isDirectory: true)

    private static let json = """
    {
      "server": { "name": "Studio", "kind": "jellyfin" },
      "items": [
        { "id": "sintel", "kind": "movie", "title": "Sintel", "year": 2010, "runtimeMin": 15,
          "genres": ["Fantasy", "Animation"], "tagline": "A girl, a dragon.", "overview": "A friendship.",
          "played": false, "positionMin": 0, "favorite": true,
          "cast": [{ "name": "Halina Reijn", "character": "Sintel (voice)" }],
          "video": "video/sintel.mkv" },
        { "id": "tears-of-steel", "kind": "movie", "title": "Tears of Steel", "year": 2012, "runtimeMin": 12,
          "genres": ["Science Fiction"], "played": true, "positionMin": 4, "favorite": false,
          "crew": [{ "name": "Ian Hubert", "job": "Director" }] },
        { "id": "caminandes", "kind": "series", "title": "Caminandes", "year": 2013, "endYear": 2016,
          "genres": ["Comedy"], "favorite": false },
        { "id": "caminandes-2", "kind": "episode", "series": "caminandes", "season": 1, "episode": 2,
          "title": "Gran Dillama", "year": 2013, "runtimeMin": 3, "played": false, "positionMin": 1 },
        { "id": "caminandes-1", "kind": "episode", "series": "caminandes", "season": 1, "episode": 1,
          "title": "Llama Drama", "year": 2013, "runtimeMin": 2, "played": true, "positionMin": 0 }
      ],
      "rows": [
        { "kind": "continueWatching", "title": "Continue Watching", "items": ["tears-of-steel", "caminandes-2", "missing"] }
      ],
      "featured": ["sintel", "tears-of-steel"],
      "watchTogether": { "room": "tears-of-steel", "participants": ["Alex", "Sam", "Kids"] },
      "profiles": ["Alex", "Sam", "Kids"]
    }
    """

    private static func catalog(_ text: String = json) throws -> ShowcaseCatalog {
        try ShowcaseCatalog(json: Data(text.utf8), folder: folder, server: server)
    }

    @Test func buildsTheTitles() throws {
        let c = try Self.catalog()
        #expect(c.server.name == "Studio")
        #expect(c.server.kind == .jellyfin)
        #expect(c.items.map(\.id) == ["sintel", "tears-of-steel", "caminandes", "caminandes-2", "caminandes-1"].map { ItemRef(server: Self.server, key: $0) })
        #expect(c.items.map(\.kind) == [.movie, .movie, .series, .episode, .episode])

        let sintel = try #require(c.item("sintel"))
        #expect(sintel.runtimeMs == 15 * 60_000)
        #expect(sintel.user == UserState(played: false, positionMs: 0, favorite: true))
        #expect(sintel.tagline == "A girl, a dragon.")
        #expect(sintel.genres == ["Fantasy", "Animation"])
        #expect(sintel.credits == [Credit(person: ItemRef(server: Self.server, key: "person-Halina Reijn"), name: "Halina Reijn", role: .actor, character: "Sintel (voice)")])
        #expect(sintel.images.poster == ImageRef(item: sintel.id, kind: .poster, tag: "showcase-poster"))
        #expect(sintel.images.backdrop?.kind == .backdrop)
        #expect(sintel.images.logo == nil)

        let tears = try #require(c.item("tears-of-steel"))
        #expect(tears.user.played)
        #expect(tears.user.positionMs == 4 * 60_000)
        #expect(tears.credits.map(\.role) == [.director])
        #expect(tears.credits.first?.character == nil)
        #expect(c.film?.id == tears.id)
    }

    @Test func episodesHangOnTheirSeries() throws {
        let c = try Self.catalog()
        let series = try #require(c.show)
        #expect(series.id.key == "caminandes")
        #expect(series.childCount == 1)
        #expect(series.user.unplayedCount == 1)

        let episode = try #require(c.item("caminandes-2"))
        #expect(episode.episode?.series == series.id)
        #expect(episode.episode?.seriesTitle == "Caminandes")
        #expect(episode.episode?.seasonNumber == 1)
        #expect(episode.episode?.episodeNumber == 2)
        #expect(episode.runtimeMs == 3 * 60_000)
        #expect(episode.user.positionMs == 60_000)

        let seasons = try #require(c.seasons[series.id])
        #expect(seasons.map(\.title) == ["Season 1"])
        #expect(seasons.first?.kind == .season)
        #expect(episode.episode?.season == seasons.first?.id)
        // In order, whatever the file's.
        #expect(c.episodes[seasons[0].id]?.map(\.id.key) == ["caminandes-1", "caminandes-2"])
    }

    @Test func buildsTheRowsAndTheRest() throws {
        let c = try Self.catalog()
        #expect(c.rows.count == 1)
        #expect(c.rows[0].kind == .continueWatching)
        #expect(c.rows[0].title == "Continue Watching")
        // An unknown id is left out.
        #expect(c.rows[0].items.map(\.id.key) == ["tears-of-steel", "caminandes-2"])
        #expect(c.featured.map(\.id.key) == ["sintel", "tears-of-steel"])
        #expect(c.video?.item.id.key == "sintel")
        #expect(c.video?.file == Self.folder.appendingPathComponent("video/sintel.mkv"))
        #expect(c.watchRoom?.names == ["Alex", "Sam", "Kids"])
        #expect(c.watchRoom?.title == "Tears of Steel")
        #expect(c.profiles == ["Alex", "Sam", "Kids"])
        #expect(c.libraries.first?.libraries.map(\.kind) == [.movies, .shows])
        #expect(c.libraries.first?.libraries.map(\.itemCount) == [2, 1])
        #expect(c.downloadable.map(\.id.key) == ["sintel", "caminandes-2", "tears-of-steel"])
    }

    @Test func decodesWithoutLogoRatingOrVideo() throws {
        let c = try Self.catalog("""
        { "server": { "name": "Studio" },
          "items": [{ "id": "spring", "kind": "movie", "title": "Spring", "someFieldOfTomorrow": 1 }] }
        """)
        let spring = try #require(c.item("spring"))
        #expect(spring.officialRating == nil)
        #expect(spring.images.logo == nil)
        #expect(spring.runtimeMs == nil)
        #expect(spring.user == UserState())
        #expect(c.video?.file == nil)
        #expect(c.rows.isEmpty)
        #expect(c.featured.isEmpty)
        #expect(c.watchRoom?.title == nil)
        #expect(c.server.kind == .jellyfin)
    }

    @Test func eachPictureHasItsOwnCacheKey() throws {
        let sintel = try #require(try Self.catalog().item("sintel"))
        let keys = [sintel.images.poster, sintel.images.backdrop, sintel.images.thumb].compactMap { $0 }.map { cacheKey($0, size: .card) }
        #expect(Set(keys).count == 3)
    }

    @Test func anEpisodeWithoutPicturesTakesItsSeries() throws {
        let c = try Self.catalog()
        let thumb = try #require(c.item("caminandes-2")?.images.thumb)
        #expect(c.artFiles(thumb).map { $0.path.replacingOccurrences(of: Self.folder.path, with: "") } == [
            "/art/caminandes-2/thumb.jpg", "/art/caminandes-2/backdrop.jpg", "/art/caminandes/thumb.jpg", "/art/caminandes/backdrop.jpg",
        ])
        let poster = try #require(c.item("sintel")?.images.poster)
        #expect(c.artFiles(poster) == [Self.folder.appendingPathComponent("art/sintel/poster.jpg")])
    }

    @Test func aMissingFolderKeepsTheSample() {
        #expect(ShowcaseCatalog.load(["app"])?.items == nil)
        #expect(ShowcaseCatalog.load(["app", "-FlickShowcase"])?.items == nil)
        #expect(ShowcaseCatalog.load(["app", "-FlickShowcase", "no/such/showcase-\(UUID().uuidString)"])?.items == nil)
    }
}
#endif
