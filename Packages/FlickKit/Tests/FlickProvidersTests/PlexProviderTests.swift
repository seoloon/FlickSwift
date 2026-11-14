import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// The catalogue half of `DESK/crates/providers/plex/src/provider.rs`. The Rust crate
/// covered it with `live.rs` only (a real server): these tests pin the same
/// requests and mappings against a stub.
@Suite struct PlexProviderTests {
    private static func container(_ metadata: [[String: Any]], extra: [String: Any] = [:]) -> (Int, [String: String], Data) {
        Stub.json(["MediaContainer": ["Metadata": metadata].merging(extra) { $1 }])
    }

    private static func movie(_ key: String, _ title: String = "T") -> [String: Any] {
        ["ratingKey": key, "type": "movie", "title": title]
    }

    @Test func everyRequestIsIdentifiedAndCarriesTheServerToken() async throws {
        let (p, session) = PlexStub.provider { _ in Self.container([]) }
        _ = try await p.search("x", limit: 5)
        let request = try #require(session.requests.first)
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "srv")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.url?.absoluteString.contains("srv") == false, "the token is a header, never in the URL")
        #expect(p.authHeaders()["X-Plex-Token"] == "srv")
        #expect(p.authHeaders()["X-Plex-Platform"] == "Windows")
        #expect(p.kind == .plex)
    }

    @Test func statusReportsOnlineUnauthorizedOrUnreachable() async {
        let (ok, _) = PlexStub.provider { _ in Stub.json(["MediaContainer": ["machineIdentifier": "m"]]) }
        guard case .online(_, let url) = await ok.status() else { Issue.record("should be online"); return }
        #expect(url == PlexStub.base)
        let (denied, _) = PlexStub.provider { _ in Stub.empty(401) }
        #expect(await denied.status() == .unauthorized)
        let (down, _) = PlexStub.provider { _ in throw URLError(.cannotConnectToHost) }
        guard case .unreachable = await down.status() else { Issue.record("should be unreachable"); return }
    }

    @Test func librariesAreTheSections() async throws {
        let (p, _) = PlexStub.provider { request in
            request.route == "/library/sections"
                ? Stub.json(["MediaContainer": ["Directory": [["key": "1", "type": "movie", "title": "Films"], ["key": "2", "type": "show", "title": "Séries"]]]])
                : Stub.empty(404)
        }
        let libraries = try await p.libraries()
        #expect(libraries.map(\.name) == ["Films", "Séries"])
        #expect(libraries.map(\.id.key) == ["section:1", "section:2"])
    }

    @Test func homeRowsFollowTheHubsAndSkipEmptyOnes() async throws {
        let (p, session) = PlexStub.provider { request in
            guard request.route == "/hubs" else { return Stub.empty(404) }
            return Stub.json(["MediaContainer": ["Hub": [
                ["hubIdentifier": "home.continue", "title": "Continue Watching", "Metadata": [Self.movie("1")]],
                ["hubIdentifier": "home.ondeck", "title": "On Deck", "Metadata": [Self.movie("2")]],
                ["hubIdentifier": "home.movies.recent", "title": "Recently Added Movies", "Metadata": [Self.movie("3")]],
                ["hubIdentifier": "home.playlists", "title": "Playlists", "Metadata": [Self.movie("4")]],
                ["hubIdentifier": "home.empty", "title": "Nothing", "Metadata": []],
                ["hubIdentifier": "movie.genre", "title": "Genre", "Metadata": [Self.movie("5")]],
                ["title": "No identifier", "Metadata": [Self.movie("6")]],
            ]]])
        }
        let rows = try await p.home()
        #expect(rows.map(\.title) == ["Continue Watching", "On Deck", "Recently Added Movies", "Playlists", "Genre", "No identifier"])
        #expect(rows.map(\.kind) == [.continueWatching, .nextUp, .recentlyAdded(library: nil), .playlists, .custom(key: "movie.genre"), .custom(key: "")])
        #expect(session.requests[0].param("count") == "20")
        #expect(session.requests[0].param("includeGuids") == "1")
    }

    @Test func itemsAreQueriedByTypeSortFiltersAndPaging() async throws {
        let (p, session) = PlexStub.provider { request in
            request.route == "/library/sections/1/all"
                ? Self.container([Self.movie("10")], extra: ["totalSize": 120, "offset": 40])
                : Stub.empty(404)
        }
        let parent = ItemRef(server: p.descriptor.id, key: "section:1")
        let person = ItemRef(server: p.descriptor.id, key: "4242")
        let query = ItemQuery(
            parent: parent, kinds: [.movie], filter: ItemFilter(genres: ["Action", "Drame"], years: [1999, 2000], person: person, unplayedOnly: true),
            sort: .rating, order: .descending, start: 40, limit: 20
        )
        let page = try await p.items(query)
        #expect(page.items.map(\.id.key) == ["10"])
        #expect(page.start == 40)
        #expect(page.total == 120)
        let r = session.requests[0]
        #expect(r.param("sort") == "audienceRating:desc")
        #expect(r.param("X-Plex-Container-Start") == "40")
        #expect(r.param("X-Plex-Container-Size") == "20")
        #expect(r.param("type") == "1")
        #expect(r.param("unwatched") == "1")
        #expect(r.param("year") == "1999,2000")
        #expect(r.param("genre") == "Action,Drame")
        #expect(r.param("actor") == "4242")
        #expect(r.param("includeGuids") == "1")
    }

    @Test func itemsOfAnItemParentAreItsChildrenAndNoParentIsTheWholeServer() async throws {
        let (p, session) = PlexStub.provider { _ in Self.container([]) }
        let season = ItemRef(server: p.descriptor.id, key: "200")
        _ = try await p.items(ItemQuery(parent: season, kinds: [.episode], limit: 10))
        _ = try await p.items(ItemQuery(kinds: [.movie], sort: .random, limit: 10))
        #expect(session.requests.map(\.route) == ["/library/metadata/200/children", "/library/all"])
        #expect(session.requests[1].param("sort") == "random")
    }

    @Test func plexHasNoFavouritesFilter() async {
        let (p, session) = PlexStub.provider { _ in Self.container([]) }
        let error = await thrownError { try await p.items(ItemQuery(kinds: [.movie], filter: ItemFilter(favoritesOnly: true), limit: 5)) }
        #expect(error?.kind == "unsupported")
        #expect(error?.message == "Plex has no favourites: use the watchlist.")
        #expect(session.requests.isEmpty)
    }

    @Test func aTitleOfAnotherServerIsRefused() async {
        let (p, session) = PlexStub.provider { _ in Self.container([]) }
        let foreign = ItemRef(server: ServerID(), key: "1")
        #expect(await thrownError { try await p.item(foreign) }?.code == FlickCode.srvForeignItem.id)
        #expect(await thrownError { try await p.children(foreign, kind: .series) } != nil)
        #expect(await thrownError { try await p.setPlayed(foreign, true) } != nil)
        #expect(session.requests.isEmpty)
    }

    @Test func itemDetailAsksForMarkersAndGUIDsAndMissingOnesAreNotFound() async throws {
        let (p, session) = PlexStub.provider { request in
            request.route == "/library/metadata/1" ? Self.container([Self.movie("1", "Dune")]) : Self.container([])
        }
        let item = try await p.item(ItemRef(server: p.descriptor.id, key: "1"))
        #expect(item.title == "Dune")
        #expect(session.requests[0].param("includeMarkers") == "1")
        #expect(session.requests[0].param("includeGuids") == "1")
        let error = await thrownError { try await p.item(ItemRef(server: p.descriptor.id, key: "2")) }
        #expect(error?.kind == "notFound")
        #expect(error?.code == FlickCode.srvPlexItem.id)
        #expect(error?.message == "The Plex server no longer has this title. Refresh the library.")
    }

    @Test func childrenUseThePathOfTheirParentKind() async throws {
        let (p, session) = PlexStub.provider { _ in Self.container([Self.movie("1")]) }
        let id = ItemRef(server: p.descriptor.id, key: "9")
        for kind in [ItemKind.series, .season, .collection, .playlist] {
            #expect(try await p.children(id, kind: kind).count == 1)
        }
        #expect(session.requests.map(\.route) == [
            "/library/metadata/9/children", "/library/metadata/9/children", "/library/collections/9/children", "/playlists/9/items",
        ])
    }

    @Test func searchKeepsTitleHubsAndCutsAtTheLimit() async throws {
        let (p, session) = PlexStub.provider { _ in
            Stub.json(["MediaContainer": ["Hub": [
                ["type": "movie", "title": "Movies", "Metadata": [Self.movie("1"), Self.movie("2")]],
                ["type": "actor", "title": "People", "Metadata": [Self.movie("9")]],
                ["type": "show", "title": "Shows", "Metadata": [["ratingKey": "3", "type": "show", "title": "S"], ["ratingKey": "4", "type": "show", "title": "S2"]]],
            ]]])
        }
        #expect(try await p.search("x", limit: 3).map(\.id.key) == ["1", "2", "3"])
        #expect(session.requests[0].param("query") == "x")
        #expect(session.requests[0].param("limit") == "3")
    }

    @Test func similarAsksForTheCount() async throws {
        let (p, session) = PlexStub.provider { _ in Self.container([Self.movie("2")]) }
        #expect(try await p.similar(ItemRef(server: p.descriptor.id, key: "1"), limit: 7).count == 1)
        #expect(session.requests[0].route == "/library/metadata/1/similar")
        #expect(session.requests[0].param("count") == "7")
    }

    @Test func adjacentEpisodesComeFromTheShowsLeaves() async throws {
        @Sendable func episode(_ key: String) -> [String: Any] { ["ratingKey": key, "type": "episode", "title": "E\(key)", "grandparentRatingKey": "100"] }
        let (p, _) = PlexStub.provider { request in
            switch request.route {
            case "/library/metadata/2": Self.container([episode("2")])
            case "/library/metadata/100/allLeaves": Self.container([episode("1"), episode("2"), episode("3")])
            default: Stub.empty(404)
            }
        }
        let adjacent = try await p.adjacentEpisodes(ItemRef(server: p.descriptor.id, key: "2"))
        #expect(adjacent.previous?.id.key == "1")
        #expect(adjacent.next?.id.key == "3")
        // A movie has no show: no neighbours.
        let (movies, _) = PlexStub.provider { _ in Self.container([Self.movie("1")]) }
        #expect(try await movies.adjacentEpisodes(ItemRef(server: movies.descriptor.id, key: "1")) == Adjacent())
    }

    @Test func markersAreReadFromTheMetadata() async throws {
        let (p, _) = PlexStub.provider { _ in
            Self.container([["ratingKey": "1", "type": "episode", "title": "E", "Marker": [
                ["type": "intro", "startTimeOffset": 1000, "endTimeOffset": 5000],
                ["type": "bookmark", "startTimeOffset": 0, "endTimeOffset": 0],
                ["type": "credits", "startTimeOffset": 90000, "endTimeOffset": 100_000],
            ]]])
        }
        let markers = try await p.markers(ItemRef(server: p.descriptor.id, key: "1"))
        #expect(markers == [Marker(kind: .intro, startMs: 1000, endMs: 5000), Marker(kind: .credits, startMs: 90000, endMs: 100_000)])
    }

    @Test func prerollsAreWhatPrecedesTheTitleInThePlayQueue() async throws {
        let (p, session) = PlexStub.provider { request in
            switch request.route {
            case "/identity": return Stub.json(["MediaContainer": ["machineIdentifier": "mach1"]])
            case "/playQueues": return Self.container([Self.movie("900"), Self.movie("901"), Self.movie("1"), Self.movie("2")])
            default: return Stub.empty(404)
            }
        }
        let prerolls = try await p.prerolls(ItemRef(server: p.descriptor.id, key: "1"))
        #expect(prerolls.map(\.key) == ["900", "901"])
        let queue = try #require(session.requests(to: "/playQueues").first)
        #expect(queue.httpMethod == "POST")
        #expect(queue.param("uri") == "server://mach1/com.plexapp.plugins.library/library/metadata/1")
        #expect(queue.param("extrasPrefixCount") == "5")
        #expect(queue.param("type") == "video")
    }

    @Test func playedStateUsesTheScrobbleEndpointsAlsoBehindAProxyPrefix() async throws {
        let prefixed = URL(string: "http://pms.test/plex/")!
        let (p, session) = PlexStub.provider(baseURL: prefixed) { _ in Stub.empty(200) }
        let id = ItemRef(server: p.descriptor.id, key: "42")
        try await p.setPlayed(id, true)
        try await p.setPlayed(id, false)
        #expect(session.requests.map(\.route) == ["/plex/:/scrobble", "/plex/:/unscrobble"])
        #expect(session.requests[0].param("key") == "42")
        #expect(session.requests[0].param("identifier") == "com.plexapp.plugins.library")
        #expect(session.requests[0].httpMethod == "GET")
    }

    @Test func imageURLsGoThroughThePhotoTranscoderUnlessOriginal() throws {
        let (p, _) = PlexStub.provider { _ in Stub.empty(404) }
        let ref = ItemRef(server: p.descriptor.id, key: "1")
        let image = ImageRef(item: ref, kind: .poster, tag: "/library/metadata/1/thumb/17")
        let card = try p.imageURL(image, size: .card)
        #expect(card.path == "/photo/:/transcode")
        #expect(URLComponents(url: card, resolvingAgainstBaseURL: false)?.queryItems?.map { "\($0.name)=\($0.value ?? "")" } == [
            "url=/library/metadata/1/thumb/17", "width=360", "height=540", "minSize=1", "upscale=0",
        ])
        #expect(!card.absoluteString.contains("srv"), "no token in an image URL")
        #expect(try p.imageURL(image, size: .original).absoluteString == "http://pms.test/library/metadata/1/thumb/17")
        let fallback = ImageRef(item: ref, kind: .poster, tag: "/:/resources/show-fallback.png")
        #expect(try p.imageURL(fallback, size: .original).absoluteString == "http://pms.test/:/resources/show-fallback.png")
        let own = ImageRef(item: ref, kind: .poster, tag: "http://pms.test/library/metadata/1/art/2")
        #expect(try p.imageURL(own, size: .original).absoluteString == "http://pms.test/library/metadata/1/art/2")
    }

    @Test func originalForeignImageGoesThroughTheServer() throws {
        let (p, _) = PlexStub.provider { _ in Stub.empty(404) }
        let ref = ItemRef(server: p.descriptor.id, key: "1")
        let foreign = ImageRef(item: ref, kind: .poster, tag: "https://metadata-static.plex.tv/x.jpg")
        for size in ImageSize.allCases {
            let url = try p.imageURL(foreign, size: size)
            #expect(url.host == "pms.test", "the token header must only reach this server")
            #expect(url.path == "/photo/:/transcode")
            #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value == foreign.tag)
        }
    }

    @Test func nonHTTPImageSchemesAreRejected() throws {
        let (p, _) = PlexStub.provider { _ in Stub.empty(404) }
        let ref = ItemRef(server: p.descriptor.id, key: "1")
        for tag in ["file:///etc/passwd", "ftp://evil.test/x.png", "javascript:alert(1)"] {
            let url = try p.imageURL(ImageRef(item: ref, kind: .poster, tag: tag), size: .original)
            #expect(url.host == "pms.test", "\(tag) must not be returned as is")
            #expect(url.scheme == "http")
        }
        #expect(plexAbsoluteURL("file:///etc/passwd") == nil)
        #expect(plexAbsoluteURL("ftp://x.test/") == nil)
    }
}
