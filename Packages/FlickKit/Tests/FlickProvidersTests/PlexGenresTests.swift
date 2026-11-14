import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/tests/genres.rs`: Plex filters by genre
/// *tag id* per library section, so a genre name is resolved in the sections of the right kind.
@Suite struct PlexGenresTests {
    /// A movie section (1), a show section (2) and a music section (3) that must never be asked.
    private static func libraries(_ request: URLRequest) -> (Int, [String: String], Data)? {
        switch request.route {
        case "/library/sections":
            Stub.json(["MediaContainer": ["Directory": [
                ["key": "1", "type": "movie", "title": "Films"],
                ["key": "2", "type": "show", "title": "Séries"],
                ["key": "3", "type": "artist", "title": "Musique"],
            ]]])
        case "/library/sections/1/genre":
            Stub.json(["MediaContainer": ["Directory": [["key": "19", "title": "Action"], ["key": "21", "title": "Science-Fiction"]]]])
        case "/library/sections/2/genre":
            Stub.json(["MediaContainer": ["Directory": [["key": "77", "title": "Drame"], ["key": "19", "title": "Action"]]]])
        case "/library/sections/3/genre":
            Stub.json([:], status: 500)
        default:
            nil
        }
    }

    @Test func genresAreListedFromTheSectionsOfTheAskedKind() async throws {
        let (p, session) = PlexStub.provider { Self.libraries($0) ?? Stub.empty(404) }
        #expect(try await p.genres(.movie) == ["Action", "Science-Fiction"])
        #expect(try await p.genres(.series) == ["Drame", "Action"])
        #expect(try await p.genres(.episode).isEmpty)
        #expect(session.requests(to: "/library/sections/3/genre").isEmpty, "the music section is never asked")
    }

    @Test func aGenreNameIsResolvedToTheTagIDOfItsSection() async throws {
        let (p, session) = PlexStub.provider { request in
            if let libraries = Self.libraries(request) { return libraries }
            if request.route == "/library/sections/1/all", request.param("type") == "1", request.param("genre") == "21",
               request.param("sort") == "titleSort:asc", request.param("X-Plex-Container-Size") == "50" {
                return Stub.json(["MediaContainer": ["Metadata": [["ratingKey": "10", "type": "movie", "title": "Dune"]]]])
            }
            return Stub.empty(404)
        }
        let query = GenreQuery(kind: .movie, genre: "science-fiction", sort: .title, order: .ascending, start: 0, limit: 50)
        let items = try await p.byGenre(query)
        #expect(items.count == 1)
        #expect(items[0].title == "Dune")
        #expect(session.requests(to: "/library/sections/1/all").count == 1)
        #expect(session.requests(to: "/library/sections/3/genre").isEmpty)
    }

    @Test func aGenreTheServerDoesNotHaveIsAnEmptyListNotAnError() async throws {
        let (p, session) = PlexStub.provider { Self.libraries($0) ?? Stub.empty(404) }
        // "Drame" exists only among the series: asking for movies must not query any section.
        let query = GenreQuery(kind: .movie, genre: "Drame", sort: .title, order: .ascending, start: 0, limit: 50)
        #expect(try await p.byGenre(query).isEmpty)
        #expect(session.requests.filter { $0.route.hasSuffix("/all") }.isEmpty)
    }
}
