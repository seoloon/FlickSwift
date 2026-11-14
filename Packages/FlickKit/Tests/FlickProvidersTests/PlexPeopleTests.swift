import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/tests/people.rs`.
@Suite struct PlexPeopleTests {
    private static let sectionList: (Int, [String: String], Data) = Stub.json(["MediaContainer": ["Directory": [
        ["key": "1", "type": "movie", "title": "Films"],
        ["key": "2", "type": "show", "title": "Séries"],
        ["key": "3", "type": "artist", "title": "Musique"],
    ]]])

    private static func titles(_ key: String, _ type: String, _ title: String) -> (Int, [String: String], Data) {
        Stub.json(["MediaContainer": ["Metadata": [["ratingKey": key, "type": type, "title": title]]]])
    }

    /// The sections of `mount_sections`: movie and show sections answer the `actor` filter,
    /// any other filter gets an empty page, and the music section is never to be asked.
    private static func sections(_ request: URLRequest, actor: String) -> (Int, [String: String], Data)? {
        switch request.route {
        case "/library/sections":
            return sectionList
        case "/library/sections/1/all", "/library/sections/2/all":
            if request.param("actor") == actor, request.param("includeGuids") == "1" {
                return request.route.contains("/1/") ? titles("10", "movie", "Forrest Gump") : titles("20", "show", "Band of Brothers")
            }
            return Stub.json(["MediaContainer": ["size": 0]])
        case "/library/sections/3/all":
            return Stub.json([:], status: 500)
        default:
            return nil
        }
    }

    @Test func titlesOfAnActorOfThisServerUseTheirTagID() async throws {
        let (p, session) = PlexStub.provider { Self.sections($0, actor: "4242") ?? Stub.empty(404) }
        let hint = ItemRef(server: p.descriptor.id, key: "4242")
        let keys = try await p.personItems("Tom Hanks", hint: hint).map(\.id.key)
        #expect(keys == ["10", "20"], "movie and show sections, music left alone")
        #expect(session.requests(to: "/library/sections/3/all").isEmpty)
        #expect(session.requests(to: "/hubs/search").isEmpty, "a person of this server needs no search")
    }

    @Test func anActorFromElsewhereIsFoundInTheSearchHubs() async throws {
        let (p, _) = PlexStub.provider { request in
            if request.route == "/hubs/search", request.param("query") == "Tom Hanks" {
                return Stub.json(["MediaContainer": ["Hub": [
                    ["type": "movie", "title": "Movies", "Metadata": []],
                    ["type": "actor", "title": "People", "Directory": [["tag": "Tom Hankson", "id": 1], ["tag": "tom hanks", "id": "4242"]]],
                ]]])
            }
            return Self.sections(request, actor: "4242") ?? Stub.empty(404)
        }
        #expect(try await p.personItems("Tom Hanks", hint: nil).count == 2)
    }

    @Test func anActorHubWithMetadataEntriesWorksToo() async throws {
        let (p, _) = PlexStub.provider { request in
            if request.route == "/hubs/search" {
                return Stub.json(["MediaContainer": ["Hub": [
                    ["type": "actor", "title": "People", "Metadata": [["ratingKey": "4242", "type": "person", "title": "Tom Hanks"]]],
                ]]])
            }
            return Self.sections(request, actor: "4242") ?? Stub.empty(404)
        }
        #expect(try await p.personItems("Tom Hanks", hint: nil).count == 2)
    }

    @Test func nobodyOfThatNameMeansNoTitles() async throws {
        let (p, session) = PlexStub.provider { request in
            request.route == "/hubs/search" ? Stub.json(["MediaContainer": ["Hub": []]]) : Stub.empty(404)
        }
        #expect(try await p.personItems("Tom Hanks", hint: nil).isEmpty)
        #expect(session.requests(to: "/library/sections").isEmpty)
    }

    @Test func aDirectorOfThisServerFindsTheTitlesTheyDirected() async throws {
        let (p, _) = PlexStub.provider { request in
            if request.route == "/library/sections/1/all", request.param("director") == "77" {
                return Self.titles("30", "movie", "That Thing You Do!")
            }
            return Self.sections(request, actor: "0") ?? Stub.empty(404)
        }
        let hint = ItemRef(server: p.descriptor.id, key: "77")
        #expect(try await p.personItems("Tom Hanks", hint: hint).map(\.id.key) == ["30"])
    }

    @Test func aPeopleHubLabelledOtherwiseIsStillRead() async throws {
        let (p, _) = PlexStub.provider { request in
            if request.route == "/hubs/search" {
                return Stub.json(["MediaContainer": ["Hub": [
                    ["type": "person", "hubIdentifier": "people", "title": "People", "Directory": [["tag": "Tom Hanks", "id": 4242]]],
                ]]])
            }
            return Self.sections(request, actor: "4242") ?? Stub.empty(404)
        }
        #expect(try await p.personItems("Tom Hanks", hint: nil).count == 2)
    }

    @Test func aTitleFoundUnderSeveralFiltersIsListedOnce() async throws {
        let (p, _) = PlexStub.provider { request in
            if request.route == "/library/sections" { return Self.sectionList }
            if request.route == "/library/sections/1/all" { return Self.titles("10", "movie", "Forrest Gump") }
            if request.route == "/library/sections/2/all" { return Stub.json(["MediaContainer": ["size": 0]]) }
            return Stub.empty(404)
        }
        let hint = ItemRef(server: p.descriptor.id, key: "4242")
        #expect(try await p.personItems("Tom Hanks", hint: hint).map(\.id.key) == ["10"], "actor, director and writer all return it")
    }
}
