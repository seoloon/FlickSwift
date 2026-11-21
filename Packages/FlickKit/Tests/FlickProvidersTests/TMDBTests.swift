import Foundation
import Testing
import FlickCore
import FlickNet
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/tmdb/tests/tmdb.rs` (14 tests); the wiremock bodies are in `Fixtures/tmdb`.
@Suite struct TMDBTests {
    static let v3 = "0123456789abcdef0123456789abcdef"
    static let v4 = "eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ4In0.c2lnbmF0dXJl"
    static let base = URL(string: "http://tmdb.test/3/")!

    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/tmdb"))
        return try Data(contentsOf: url)
    }

    static func ok(_ name: String) -> (Int, [String: String], Data) {
        ((try? fixture(name)).map { (200, ["Content-Type": "application/json"], $0) }) ?? Stub.empty(500)
    }

    static func tmdb(key: String = v3, _ handler: @escaping StubHandler) throws -> (tmdb: TMDB, session: StubSession) {
        let (client, session) = HTTPClient.recordingStub(handler)
        return (try TMDB(http: client, key: key, base: base), session)
    }

    @Test func keysAreRecognisedByFormat() throws {
        let http = HTTPClient.stubbed { _ in Stub.empty(200) }
        _ = try TMDB(http: http, key: Self.v3)
        _ = try TMDB(http: http, key: Self.v4)
        do {
            _ = try TMDB(http: http, key: "not a key")
            Issue.record("a bad key was accepted")
        } catch {
            guard case .invalid(let message) = error else { Issue.record("wrong error \(error)"); return }
            #expect(message.contains("FLK-SRV-006"))
            #expect(message.contains("This is not a TMDB key. Use the v3 API key or the v4 read access token from your TMDB account."))
        }
    }

    @Test func v3KeyGoesInTheQueryV4InTheHeader() async throws {
        let (v3, s3) = try Self.tmdb(key: Self.v3) { _ in Self.ok("authentication") }
        let (v4, s4) = try Self.tmdb(key: Self.v4) { _ in Self.ok("authentication") }
        try await v3.check()
        try await v4.check()
        let r3 = try #require(s3.requests.first)
        #expect(r3.route == "/3/authentication")
        #expect(r3.param("api_key") == Self.v3)
        #expect(r3.value(forHTTPHeaderField: "Authorization") == nil, "no v3 key in a header")
        let r4 = try #require(s4.requests.first)
        #expect(r4.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.v4)")
        #expect(r4.param("api_key") == nil)
        #expect(s3.requests.count == 1 && s4.requests.count == 1)
    }

    @Test func anInvalidKeyIsUnauthorized() async throws {
        let (t, _) = try Self.tmdb { _ in Stub.empty(401) }
        let error = await thrownError { try await t.check() }
        #expect(error == .unauthorized)
    }

    @Test func personMapsTheFilmographyMostVotedFirst() async throws {
        let (t, session) = try Self.tmdb { $0.route == "/3/person/31" && $0.param("language") == "fr-FR" ? Self.ok("person-fr") : Stub.empty(404) }
        let p = try await t.person(id: 31, language: "fr-FR")
        #expect(p.biography == "Acteur américain.")
        #expect(p.birthday?.description == "1956-07-09")
        #expect(p.knownTitles == ["Forrest Gump", "Toy Story", "That Thing You Do!"], "no talk-show self, no duplicate")
        #expect(p.knownFor[0].kind == .movie)
        #expect(p.knownFor[0].year == 1994)
        #expect(p.knownFor[2].role == "Director")
        #expect(session.requests[0].param("append_to_response") == "combined_credits")
    }

    @Test func anEmptyBiographyFallsBackToEnglish() async throws {
        let (t, _) = try Self.tmdb { request in
            switch request.param("language") {
            case "fr-FR": Self.ok("person-empty-bio")
            case "en-US": Self.ok("person-en")
            default: Stub.empty(404)
            }
        }
        let p = try await t.person(id: 31, language: "fr-FR")
        #expect(p.biography == "American actor.")
        #expect(p.knownFor.count == 3, "the filmography stays from the first call")
    }

    @Test func identifyPrefersTheCastOfTheTitle() async throws {
        let (t, _) = try Self.tmdb { request in
            switch request.route {
            case "/3/movie/100/credits": Self.ok("credits-evans")
            case "/3/search/person": Self.ok("search-evans")
            default: Stub.empty(404)
            }
        }
        #expect(try await t.identify(name: "chris  evans", from: (.movie, "100"), known: nil) == 16828, "the title's cast wins over popularity")
        #expect(try await t.identify(name: "Chris Evans", from: nil, known: nil) == 999, "else the most popular namesake")
        #expect(try await t.identify(name: "Chris Evans", from: nil, known: "42") == 42, "a TMDB id the server knows is used as is")
    }

    @Test func pickByNameTakesTheMostPopularExactMatch() {
        let people = [
            PersonRef(id: 1, name: "Léa Seydoux", popularity: 5),
            PersonRef(id: 2, name: "Lea Seydoux", popularity: 9),
            PersonRef(id: 3, name: "Léa", popularity: 50),
        ]
        #expect(TMDB.pickByName(people, name: "LÉA SEYDOUX") == 2)
        #expect(TMDB.pickByName(people, name: "Nobody") == nil)
    }

    @Test func imageURLsOnlyForTMDBFiles() {
        #expect(TMDB.imageURL("w342/abc_D-1.jpg")?.absoluteString == "https://image.tmdb.org/t/p/w342/abc_D-1.jpg")
        #expect(TMDB.imageURL("h632/x.png") != nil)
        for bad in ["original/abc.jpg", "w342/../x.jpg", "w342/abc.gif", "w342/a/b.jpg", "w342/", "https://evil/x.jpg", "w342/abc.jpg?x=1"] {
            #expect(TMDB.imageURL(bad) == nil, "\(bad)")
        }
    }

    @Test func mergedDetailsPreferTMDBAndKeepServerDataWithoutIt() {
        let server = PersonInfo(id: ItemRef(server: ServerID(), key: "p1"), name: "Tom Hanks", overview: "Server bio")
        let alone = mergeDetails(name: "Tom Hanks", server: server, tmdb: nil, used: .noKey)
        #expect(alone.biography == "Server bio")
        #expect(alone.tmdb == .noKey)
        #expect(alone.knownFor.isEmpty)
        let nothing = mergeDetails(name: "Someone", server: nil, tmdb: nil, used: .unavailable)
        #expect(nothing.name == "Someone")
    }

    @Test func theTitlesCastBeatsAnIDTheServerKnows() async throws {
        // Servers keep one record per name: a namesake's TMDB id may be on it.
        let (t, _) = try Self.tmdb { $0.route == "/3/movie/100/credits" ? Self.ok("credits-evans-unpopular") : Stub.empty(404) }
        #expect(try await t.identify(name: "Chris Evans", from: (.movie, "100"), known: "42") == 16828)
    }

    @Test func aFailedCastLookupFallsBackToSearch() async throws {
        let (t, _) = try Self.tmdb { $0.route == "/3/search/person" ? Self.ok("search-evans-low") : Stub.empty(404) }
        #expect(try await t.identify(name: "Chris Evans", from: (.tv, "555"), known: nil) == 999)
    }

    @Test func aFailedEnglishFallbackKeepsTheFirstAnswer() async throws {
        let (t, _) = try Self.tmdb { $0.param("language") == "fr-FR" ? Self.ok("person-empty-bio") : Stub.empty(500) }
        let p = try await t.person(id: 31, language: "fr-FR")
        #expect(p.biography == nil)
        #expect(p.knownFor.count == 3)
    }

    @Test func appearancesAsOneselfAreLeftOutWhateverTheWording() async throws {
        let (t, _) = try Self.tmdb { $0.route == "/3/person/7" ? Self.ok("person-self-roles") : Stub.empty(404) }
        let p = try await t.person(id: 7, language: "en-US")
        #expect(p.knownTitles == ["Real"])
    }

    @Test func debugOutputNeverShowsTheKey() throws {
        let http = HTTPClient.stubbed { _ in Stub.empty(200) }
        for key in [Self.v3, Self.v4] {
            let t = try TMDB(http: http, key: key)
            #expect(!"\(t)".contains(key))
            #expect(!String(reflecting: t).contains(key))
            #expect(!"\(Redact.tokens("http://tmdb.test/3/x?api_key=\(key)&a=1"))".contains(key))
        }
    }

    @Test func peopleCodableRoundTrip() throws {
        let p = TMDBPerson(id: 1, name: "A", birthday: CalendarDate(year: 1990, month: 1, day: 2), knownFor: [KnownFor(kind: .movie, title: "T", tmdbID: "9", voteCount: 3)])
        #expect(try JSONDecoder().decode(TMDBPerson.self, from: JSONEncoder().encode(p)) == p)
        let r = PersonRef(id: 1, name: "A", popularity: 2.5)
        #expect(try JSONDecoder().decode(PersonRef.self, from: JSONEncoder().encode(r)) == r)
    }
}

private extension TMDBPerson {
    var knownTitles: [String] { knownFor.map(\.title) }
}
