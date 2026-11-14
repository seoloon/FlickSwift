import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/tests/watchlist.rs` and of the `#[test]`
/// of `DESK/crates/providers/plex/src/watchlist.rs`.
@Suite struct PlexWatchlistTests {
    private static func watchlistPage(_ request: URLRequest) -> (Int, [String: String], Data)? {
        guard request.route == "/library/sections/watchlist/all", request.value(forHTTPHeaderField: "X-Plex-Token") == "acct" else { return nil }
        return Stub.json(["MediaContainer": ["Metadata": [
            ["ratingKey": "5d77a", "type": "movie", "title": "Dune", "guid": "plex://movie/5d77a"],
            ["ratingKey": "5d77b", "type": "show", "title": "Severance", "guid": "plex://show/5d77b"],
        ]]])
    }

    @Test func discoverKeysComeFromPlexGUIDsOnly() {
        #expect(PlexWatchlist.discoverKey("plex://movie/5d776b59ad5437001f79c6f8") == "5d776b59ad5437001f79c6f8")
        #expect(PlexWatchlist.discoverKey("plex://episode/abc") == "abc")
        #expect(PlexWatchlist.discoverKey("com.plexapp.agents.imdb://tt123") == nil)
        #expect(PlexWatchlist.discoverKey("plex://movie/") == nil)
    }

    @Test func readsTheWatchlistOnceThenFromCache() async throws {
        let (client, session) = PlexStub.client { Self.watchlistPage($0) ?? Stub.empty(404) }
        let w = PlexStub.watchlist(client: client)
        let guids = try await w.entries().map(\.guid)
        #expect(guids == ["plex://movie/5d77a", "plex://show/5d77b"])
        #expect(try await w.contains("plex://show/5d77b"))
        #expect(try await !w.contains("plex://movie/other"))
        #expect(session.requests(to: "/library/sections/watchlist/all").count == 1)
    }

    @Test func concurrentReadersShareOneFetch() async throws {
        let (client, session) = PlexStub.client { Self.watchlistPage($0) ?? Stub.empty(404) }
        let w = PlexStub.watchlist(client: client)
        async let a = w.entries()
        async let b = w.entries()
        async let c = w.contains("plex://movie/5d77a")
        _ = try await (a, b, c)
        #expect(session.requests(to: "/library/sections/watchlist/all").count == 1)
    }

    @Test func addsAndRemovesByDiscoverKey() async throws {
        let (client, session) = PlexStub.client { request in
            guard request.httpMethod == "PUT", request.param("ratingKey") == "5d77a" else { return Stub.empty(404) }
            return Stub.empty(200)
        }
        let w = PlexStub.watchlist(client: client)
        try await w.set("plex://movie/5d77a", true)
        try await w.set("plex://movie/5d77a", false)
        #expect(session.requests(to: "/actions/addToWatchlist").count == 1)
        #expect(session.requests(to: "/actions/removeFromWatchlist").count == 1)
        let error = await thrownError { try await w.set("local://123", true) }
        #expect(error?.kind == "unsupported", "only Plex catalogue titles can be watchlisted")
        #expect(session.requests.count == 2, "a title outside the catalogue sends nothing")
    }

    @Test func aChangeIsSeenByTheNextRead() async throws {
        let (client, session) = PlexStub.client { request in
            if request.httpMethod == "PUT" { return Stub.empty(200) }
            return Self.watchlistPage(request) ?? Stub.empty(404)
        }
        let w = PlexStub.watchlist(client: client)
        _ = try await w.entries()
        try await w.set("plex://movie/5d77a", false)
        _ = try await w.entries()
        #expect(session.requests(to: "/library/sections/watchlist/all").count == 2)
    }

    @Test func aTokenOfAnotherAccountIsNotUsed() async {
        let (client, session) = PlexStub.client { request in
            if request.route == "/api/v2/user" { return Stub.json(["id": 99, "uuid": "u99", "title": "Someone else"]) }
            return Self.watchlistPage(request) ?? Stub.empty(404)
        }
        let w = PlexStub.watchlist(client: client, expectedUser: "11")
        let error = await thrownError { try await w.entries() }
        #expect(error?.kind == "unsupported")
        #expect(error?.code == FlickCode.srvWatchlistAccount.id)
        #expect(session.requests(to: "/library/sections/watchlist/all").isEmpty)
        // The owner is checked once: a second try does not ask plex.tv again.
        _ = await thrownError { try await w.entries() }
        #expect(session.requests(to: "/api/v2/user").count == 1)
    }

    @Test func aTokenOfTheExpectedAccountIsUsed() async throws {
        let (client, _) = PlexStub.client { request in
            if request.route == "/api/v2/user" { return Stub.json(["id": 11, "uuid": "u11", "title": "Antoine"]) }
            return Self.watchlistPage(request) ?? Stub.empty(404)
        }
        #expect(try await PlexStub.watchlist(client: client, expectedUser: "11").entries().count == 2)
    }

    @Test func favouritesAreTheLibraryCopiesOfWatchlistedTitles() async throws {
        let (client, session) = PlexStub.client { request in
            if let page = Self.watchlistPage(request) { return page }
            guard request.route == "/library/all" else { return Stub.empty(404) }
            switch request.param("guid") {
            case "plex://movie/5d77a":
                return Stub.json(["MediaContainer": ["Metadata": [["ratingKey": "42", "type": "movie", "title": "Dune", "guid": "plex://movie/5d77a"]]]])
            case "plex://show/5d77b":
                return Stub.json(["MediaContainer": ["size": 0]])
            default:
                return Stub.empty(404)
            }
        }
        let provider = PlexStub.provider(client: client, watchlist: PlexStub.watchlist(client: client))
        let favs = try await provider.favorites(limit: 50)
        #expect(favs.count == 1, "a watchlisted title that is not on this server is left out")
        #expect(favs[0].id.key == "42")
        #expect(favs[0].user.favorite)
        #expect(session.requests(to: "/library/sections/watchlist/all").count == 1)
    }

    @Test func favouritesAreLimitedAndKeepTheWatchlistOrder() async throws {
        let (client, session) = PlexStub.client { request in
            if let page = Self.watchlistPage(request) { return page }
            guard request.route == "/library/all", let guid = request.param("guid") else { return Stub.empty(404) }
            let key = guid.hasSuffix("5d77a") ? "42" : "43"
            return Stub.json(["MediaContainer": ["Metadata": [["ratingKey": key, "type": "movie", "title": key]]]])
        }
        let provider = PlexStub.provider(client: client, watchlist: PlexStub.watchlist(client: client))
        #expect(try await provider.favorites(limit: 2).map(\.id.key) == ["42", "43"])
        #expect(try await provider.favorites(limit: 1).map(\.id.key) == ["42"])
        #expect(session.requests(to: "/library/all").count == 3)
    }

    @Test func withoutAPlexTVSignInThereAreNoFavourites() async {
        let (provider, session) = PlexStub.provider { _ in Stub.empty(404) }
        let error = await thrownError { try await provider.favorites(limit: 50) }
        #expect(error?.kind == "unsupported")
        #expect(error?.code == FlickCode.authPlexAccount.id)
        let set = await thrownError { try await provider.setFavorite(ItemRef(server: provider.descriptor.id, key: "42"), true) }
        #expect(set?.kind == "unsupported")
        #expect(session.requests.isEmpty)
    }

    @Test func favouriteTogglesGoThroughTheWatchlistWithTheTitlesGUID() async throws {
        let (client, session) = PlexStub.client { request in
            if request.route == "/library/metadata/42" {
                return Stub.json(["MediaContainer": ["Metadata": [["ratingKey": "42", "type": "movie", "title": "Dune", "guid": "plex://movie/5d77a"]]]])
            }
            if request.route == "/actions/addToWatchlist" { return Stub.empty(200) }
            return Stub.empty(404)
        }
        let provider = PlexStub.provider(client: client, watchlist: PlexStub.watchlist(client: client))
        try await provider.setFavorite(ItemRef(server: provider.descriptor.id, key: "42"), true)
        #expect(session.requests(to: "/actions/addToWatchlist").first?.param("ratingKey") == "5d77a")
    }

    @Test func aLibraryTitleOutsideThePlexCatalogueCannotBeFavourited() async {
        let (client, _) = PlexStub.client { request in
            request.route == "/library/metadata/42"
                ? Stub.json(["MediaContainer": ["Metadata": [["ratingKey": "42", "type": "movie", "title": "Home movie", "guid": "local://42"]]]])
                : Stub.empty(404)
        }
        let provider = PlexStub.provider(client: client, watchlist: PlexStub.watchlist(client: client))
        let error = await thrownError { try await provider.setFavorite(ItemRef(server: provider.descriptor.id, key: "42"), true) }
        #expect(error?.kind == "unsupported")
        #expect(error?.code == FlickCode.srvPlexCatalogue.id)
    }

    @Test func theDetailShowsWatchlistMembershipAndSurvivesPlexTVBeingDown() async throws {
        let detail = Stub.json(["MediaContainer": ["Metadata": [["ratingKey": "42", "type": "movie", "title": "Dune", "guid": "plex://movie/5d77a"]]]])
        let (client, _) = PlexStub.client { request in
            if request.route == "/library/metadata/42" { return detail }
            return Self.watchlistPage(request) ?? Stub.empty(404)
        }
        let provider = PlexStub.provider(client: client, watchlist: PlexStub.watchlist(client: client))
        #expect(try await provider.item(ItemRef(server: provider.descriptor.id, key: "42")).user.favorite)

        let (downClient, _) = PlexStub.client { request in
            request.route == "/library/metadata/42" ? detail : Stub.empty(503)
        }
        let down = PlexStub.provider(client: downClient, watchlist: PlexStub.watchlist(client: downClient))
        #expect(try await !down.item(ItemRef(server: down.descriptor.id, key: "42")).user.favorite)
    }

    @Test func readsEveryPageOfALongWatchlistInPagesPlexTVAccepts() async throws {
        // plex.tv answers 400 to page sizes it does not accept; unmatched
        // requests get a 404 here, so a wrong size fails the test too.
        let (client, _) = PlexStub.client { request in
            guard request.route == "/library/sections/watchlist/all", request.param("X-Plex-Container-Size") == "100" else { return Stub.empty(404) }
            switch request.param("X-Plex-Container-Start") {
            case "0":
                return Stub.json(["MediaContainer": ["totalSize": 101, "Metadata": [
                    // Discover's own shape: tag ids are strings, not numbers.
                    ["ratingKey": "5d77a", "type": "movie", "title": "Dune", "guid": "plex://movie/5d77a",
                     "Genre": [["id": "5d7768254de0ee001fcc8034", "tag": "Science Fiction"]]],
                ]]])
            case "100":
                return Stub.json(["MediaContainer": ["totalSize": 101, "Metadata": [
                    ["ratingKey": "5d77c", "type": "show", "title": "Andor", "guid": "plex://show/5d77c"],
                ]]])
            default:
                return Stub.empty(404)
            }
        }
        #expect(try await PlexStub.watchlist(client: client).entries().map(\.title) == ["Dune", "Andor"])
    }

    @Test func theTokenTravelsInAHeaderNeverInTheURL() async throws {
        let (client, session) = PlexStub.client { Self.watchlistPage($0) ?? Stub.empty(404) }
        _ = try await PlexStub.watchlist(client: client).entries()
        for request in session.requests {
            #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "acct")
            #expect(request.url?.absoluteString.contains("acct") == false)
        }
    }
}
