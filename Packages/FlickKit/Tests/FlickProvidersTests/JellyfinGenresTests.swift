import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/genres.rs`.
@Suite struct JellyfinGenresTests {
    private static func genres(_ request: URLRequest) -> (Int, [String: String], Data)? {
        guard request.route == "/Genres", request.param("IncludeItemTypes") == "Movie" else { return nil }
        return Stub.json([
            "Items": [["Id": "g1", "Name": "Action", "Type": "Genre"], ["Id": "g2", "Name": "Science Fiction", "Type": "Genre"]],
            "TotalRecordCount": 2,
        ])
    }

    @Test func listsTheGenresOfTheAskedKind() async throws {
        let (p, _) = Stub.provider { Self.genres($0) ?? Stub.empty(404) }
        #expect(try await p.genres(.movie) == ["Action", "Science Fiction"])
    }

    @Test func listsTitlesOfAGenreWithTheServersOwnSpellingAndNoLibraryRestriction() async throws {
        let (p, session) = Stub.provider { request in
            if let genres = Self.genres(request) { return genres }
            if request.route == "/Items", request.param("Genres") == "Science Fiction", request.param("IncludeItemTypes") == "Movie",
               request.param("Recursive") == "true", request.param("SortBy") == "Random", request.param("Limit") == "1" {
                return Stub.json(["Items": [["Id": "m1", "Name": "Dune", "Type": "Movie"]], "TotalRecordCount": 1])
            }
            return Stub.empty(404)
        }
        let query = GenreQuery(kind: .movie, genre: "science fiction", sort: .random, order: .ascending, start: 0, limit: 1)
        let items = try await p.byGenre(query)
        #expect(items.count == 1)
        #expect(items[0].title == "Dune")
        let itemRequests = session.requests(to: "/Items")
        #expect(itemRequests.count == 1)
        #expect(itemRequests[0].param("ParentId") == nil)
    }

    @Test func anUnknownGenreAsksForNoTitles() async throws {
        let (p, session) = Stub.provider { Self.genres($0) ?? Stub.json([:], status: 500) }
        let query = GenreQuery(kind: .movie, genre: "Western", sort: .title, order: .ascending, start: 0, limit: 50)
        #expect(try await p.byGenre(query).isEmpty)
        #expect(session.requests(to: "/Items").isEmpty)
    }
}
