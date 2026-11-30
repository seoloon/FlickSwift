import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Fewer requests, same answers: an episode's neighbours from its season,
/// genre lookups kept a minute.
@Suite struct ProviderLookupTests {
    private static func episodes(_ keys: [String]) -> (Int, [String: String], Data) {
        Stub.json(["MediaContainer": ["Metadata": keys.map {
            ["ratingKey": $0, "type": "episode", "title": "E\($0)", "parentRatingKey": "10", "grandparentRatingKey": "100"]
        }]])
    }

    private static func show(_ request: URLRequest) -> (Int, [String: String], Data) {
        switch request.route {
        case "/library/metadata/2": episodes(["2"])
        case "/library/metadata/3": episodes(["3"])
        case "/library/metadata/10/children": episodes(["1", "2", "3"])
        case "/library/metadata/100/allLeaves": episodes(["1", "2", "3", "4"])
        default: Stub.empty(404)
        }
    }

    @Test func anEpisodeInsideItsSeasonIsAnsweredByTheSeason() async throws {
        let (p, session) = PlexStub.provider { Self.show($0) }
        let adjacent = try await p.adjacentEpisodes(ItemRef(server: p.descriptor.id, key: "2"))
        #expect(adjacent.previous?.id.key == "1" && adjacent.next?.id.key == "3")
        #expect(session.requests(to: "/library/metadata/100/allLeaves").isEmpty)
    }

    @Test func theLastEpisodeOfASeasonStillReachesTheNextSeason() async throws {
        let (p, session) = PlexStub.provider { Self.show($0) }
        let adjacent = try await p.adjacentEpisodes(ItemRef(server: p.descriptor.id, key: "3"))
        #expect(adjacent.previous?.id.key == "2" && adjacent.next?.id.key == "4")
        #expect(session.requests(to: "/library/metadata/100/allLeaves").count == 1)
    }

    @Test func genreTilesShareOneLookupOfTheSectionsAndTheirGenres() async throws {
        let (p, session) = PlexStub.provider { request in
            switch request.route {
            case "/library/sections": Stub.json(["MediaContainer": ["Directory": [["key": "1", "type": "movie", "title": "Films"]]]])
            case "/library/sections/1/genre": Stub.json(["MediaContainer": ["Directory": [["key": "19", "title": "Action"], ["key": "21", "title": "Drama"]]]])
            case "/library/sections/1/all": Self.episodes([])
            default: Stub.empty(404)
            }
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for genre in ["Action", "Drama", "Action"] {
                group.addTask { _ = try await p.byGenre(GenreQuery(kind: .movie, genre: genre, sort: .title, order: .ascending, start: 0, limit: 5)) }
            }
            try await group.waitForAll()
        }
        #expect(session.requests(to: "/library/sections").count == 1)
        #expect(session.requests(to: "/library/sections/1/genre").count == 1)
        #expect(session.requests(to: "/library/sections/1/all").count == 3)
    }

    @Test func aFailedLookupIsAskedAgain() async throws {
        let cache = ShortCache<String, Int>()
        await #expect(throws: FlickError.self) {
            try await cache.value("k") { () async throws(FlickError) -> Int in throw .unsupported("down") }
        }
        #expect(try await cache.value("k") { () async throws(FlickError) -> Int in 7 } == 7)
        #expect(try await cache.value("k") { () async throws(FlickError) -> Int in 8 } == 7, "kept")
    }
}
