import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/people.rs`.
@Suite struct JellyfinPeopleTests {
    private static func itemsOf(_ request: URLRequest, person: String) -> (Int, [String: String], Data)? {
        guard request.route == "/Items", request.param("PersonIds") == person,
              request.param("IncludeItemTypes") == "Movie,Series", request.param("Recursive") == "true" else { return nil }
        return Stub.json(["Items": [["Id": "m1", "Name": "Forrest Gump", "Type": "Movie"]], "TotalRecordCount": 1])
    }

    @Test func readsAPersonOfThisServer() async throws {
        let (p, _) = Stub.provider { request in
            guard request.route == "/Items/p1", request.param("userId") == "u1" else { return Stub.empty(404) }
            return Stub.json([
                "Id": "p1", "Name": "Tom Hanks", "Type": "Person", "Overview": "Bio",
                "PremiereDate": "1956-07-09T00:00:00.0000000Z", "ProductionLocations": ["Concord"],
                "ProviderIds": ["Tmdb": "31"], "ImageTags": ["Primary": "t1"],
            ])
        }
        let id = ItemRef(server: p.descriptor.id, key: "p1")
        let person = try await p.person(id)
        #expect(person.name == "Tom Hanks")
        #expect(person.overview == "Bio")
        #expect(person.birth?.description == "1956-07-09")
        #expect(person.birthplace == "Concord")
        #expect(person.externalIds.tmdb == "31")
        let image = try #require(person.image)
        #expect(image.tag == "Primary/t1")
        #expect(image.item.key == "p1")
    }

    @Test func titlesOfAPersonOfThisServerUseTheirID() async throws {
        let (p, session) = Stub.provider { Self.itemsOf($0, person: "p1") ?? Stub.empty(404) }
        let hint = ItemRef(server: p.descriptor.id, key: "p1")
        let items = try await p.personItems("Tom Hanks", hint: hint)
        #expect(items.map(\.id.key) == ["m1"])
        #expect(session.requests(to: "/Items").count == 1)
    }

    @Test func titlesOfAPersonFromElsewhereAreFoundByExactName() async throws {
        let (p, session) = Stub.provider { request in
            if request.route == "/Persons", request.param("searchTerm") == "Tom Hanks" {
                return Stub.json(["Items": [["Id": "p9", "Name": "Tom Hankson", "Type": "Person"], ["Id": "p1", "Name": "tom hanks", "Type": "Person"]]])
            }
            return Self.itemsOf(request, person: "p1") ?? Stub.empty(404)
        }
        let elsewhere = ItemRef(server: ServerID(), key: "4242")
        #expect(try await p.personItems("Tom Hanks", hint: elsewhere).count == 1)
        #expect(session.requests(to: "/Items").count == 1)
    }

    @Test func nobodyOfThatNameMeansNoTitles() async throws {
        let (p, session) = Stub.provider { request in
            if request.route == "/Persons" {
                return Stub.json(["Items": [["Id": "p9", "Name": "Tom Hankson", "Type": "Person"]]])
            }
            return Stub.json([:], status: 500)
        }
        #expect(try await p.personItems("Tom Hanks", hint: nil).isEmpty)
        #expect(session.requests(to: "/Items").isEmpty)
    }
}
