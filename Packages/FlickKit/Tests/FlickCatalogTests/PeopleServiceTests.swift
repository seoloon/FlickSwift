import Foundation
import Testing
import FlickCore
import FlickNet
import FlickProviders
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

/// Port of the 4 tests of `DESK/app/src/commands/people.rs`, plus the key check and the wiring.
@Suite @MainActor struct PeopleServiceTests {
    nonisolated static let v3 = "0123456789abcdef0123456789abcdef"
    nonisolated static let base = URL(string: "http://tmdb.test/3/")!

    static func titled(_ kind: ItemKind, _ tmdb: String?) -> MediaItem {
        var item = MediaItem(id: ItemRef(server: ServerID(), key: "1"), kind: kind, title: "T")
        item.externalIds.tmdb = tmdb
        return item
    }

    nonisolated static func status(_ code: Int) -> (Int, [String: String], Data) { (code, [:], Data()) }

    nonisolated static func json(_ body: String) -> (Int, [String: String], Data) {
        (200, ["Content-Type": "application/json"], Data(body.utf8))
    }

    @Test func anEpisodeIsToldApartByItsSeriesCast() {
        let episode = Self.titled(.episode, "999")
        let series = Self.titled(.series, "1399")
        let found = PeopleService.castSource(episode, series: series)
        #expect(found?.kind == .tv && found?.tmdbID == "1399", "never the episode's own id")
        #expect(PeopleService.castSource(episode, series: nil) == nil)
        let movie = PeopleService.castSource(Self.titled(.movie, "13"), series: nil)
        #expect(movie?.kind == .movie && movie?.tmdbID == "13")
    }

    @Test func someoneTMDBDoesNotKnowIsNotSearchedAgainAndAgain() async throws {
        let (client, session) = HTTPClient.recordingStub { _ in Self.json(#"{"results":[]}"#) }
        let tmdb = try TMDB(http: client, key: Self.v3, base: Self.base)
        let cache = try MetadataCache(path: nil)
        let person = ItemRef(server: ServerID(), key: "p1")
        for _ in 0..<2 {
            let found = try await PeopleService.tmdbPerson(cache: cache, tmdb: tmdb, person: person, name: "Nobody", title: nil, known: nil, language: "en-US")
            #expect(found == nil)
        }
        #expect(session.requests.count == 1, "the second look-up comes from the cache")
    }

    @Test func anOldAnswerIsServedWhenTMDBDoesNotAnswer() async throws {
        let tmdb = try TMDB(http: .stubbed { _ in Self.status(503) }, key: Self.v3, base: Self.base)
        let cache = try MetadataCache(path: nil)
        let person = ItemRef(server: ServerID(), key: "p1")
        let old = TMDBPerson(id: 31, name: "Tom Hanks", biography: "Bio")
        // Both entries already past their week.
        try await cache.put(server: "tmdb", key: PeopleService.matchKey(person, title: nil), value: Optional(31), ttlSecs: 0)
        try await cache.put(server: "tmdb", key: "tmdb:person:31:en-US", value: old, ttlSecs: 0)
        let found = try await PeopleService.tmdbPerson(cache: cache, tmdb: tmdb, person: person, name: "Tom Hanks", title: nil, known: nil, language: "en-US")
        #expect(found == old)
    }

    @Test func aMatchIsRememberedPerTitleItWasFoundFrom() {
        let person = ItemRef(server: ServerID(), key: "p1")
        let a = PeopleService.matchKey(person, title: (.movie, "100"))
        let b = PeopleService.matchKey(person, title: (.movie, "200"))
        #expect(a != b, "a namesake found from another title is not reused")
        #expect(a != PeopleService.matchKey(person, title: nil))
    }

    @Test func aKeyIsCheckedBeforeItIsStored() async throws {
        let backend = MemoryBackend()
        let cache = try MetadataCache(path: nil)
        let rejected = PeopleService(catalog: Catalog(cache: cache, ttlSecs: 60), cache: cache, http: .stubbed { _ in Self.status(401) }, secrets: backend, tmdbBase: Self.base)
        await #expect(throws: FlickError.self) { try await rejected.setKey(Self.v3) }
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == nil, "a refused key never reaches the keychain")
        #expect(!rejected.tmdbConnected)

        let accepted = PeopleService(catalog: Catalog(cache: cache, ttlSecs: 60), cache: cache, http: .stubbed { _ in Self.json("{}") }, secrets: backend, tmdbBase: Self.base)
        try await accepted.setKey("  \(Self.v3)\n")
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == Self.v3)
        #expect(accepted.tmdbConnected)

        let restarted = PeopleService(catalog: Catalog(cache: cache, ttlSecs: 60), cache: cache, http: .stubbed { _ in Self.status(500) }, secrets: backend, tmdbBase: Self.base)
        #expect(restarted.tmdbConnected, "the stored key is picked up at start")
        try restarted.removeKey()
        #expect(!restarted.tmdbConnected)
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == nil)
    }

    /// New network settings applied while a key is being checked: the stored
    /// client uses them, not the ones the check started with.
    @Test func aKeySetDuringNewNetworkSettingsUsesTheNewOnes() async throws {
        let cache = try MetadataCache(path: nil)
        let catalog = Catalog(cache: cache, ttlSecs: 60)
        let d = FakeProvider.makeDescriptor()
        let id = ItemRef(server: d.id, key: "p1")
        await catalog.add(FakeProvider(descriptor: d, person: PersonInfo(id: id, name: "Tom Hanks")))
        let held = DispatchSemaphore(value: 0)
        let (old, oldSession) = HTTPClient.recordingStub { _ in
            _ = held.wait(timeout: .now() + 5)
            return Self.json("{}")
        }
        let (new, newSession) = HTTPClient.recordingStub { _ in Self.json(#"{"results":[]}"#) }
        let people = PeopleService(catalog: catalog, cache: cache, http: old, secrets: MemoryBackend(), tmdbBase: Self.base)

        let setting = Task { @MainActor in try await people.setKey(Self.v3) }
        await eventually { !oldSession.requests.isEmpty }
        people.apply(http: new)
        held.signal()
        try await setting.value

        #expect(people.tmdbConnected)
        _ = await people.personDetails(id, name: "Tom Hanks", from: nil, language: "en-US")
        #expect(oldSession.requests.count == 1, "only the check")
        #expect(newSession.requests.count == 1, "the search goes through the new settings")
    }

    @Test func detailsTellWhyTMDBDidNotContribute() async throws {
        let cache = try MetadataCache(path: nil)
        let catalog = Catalog(cache: cache, ttlSecs: 60)
        let d = FakeProvider.makeDescriptor()
        let id = ItemRef(server: d.id, key: "p1")
        await catalog.add(FakeProvider(descriptor: d, person: PersonInfo(id: id, name: "Tom Hanks", overview: "Server bio")))

        let none = PeopleService(catalog: catalog, cache: cache, http: .stubbed { _ in Self.status(500) }, secrets: MemoryBackend(), tmdbBase: Self.base)
        let noKey = await none.personDetails(id, name: "Tom Hanks", from: nil, language: "en-US")
        #expect(noKey.tmdb == .noKey && noKey.biography == "Server bio")
        #expect(await none.personServer(id, name: "Tom Hanks").tmdb == .unavailable)

        let backend = MemoryBackend()
        try Secrets.store(Self.v3, key: "tmdb-key", in: backend)
        let down = PeopleService(catalog: catalog, cache: cache, http: .stubbed { _ in Self.status(503) }, secrets: backend, tmdbBase: Self.base)
        let unavailable = await down.personDetails(id, name: "Tom Hanks", from: nil, language: "en-US")
        #expect(unavailable.tmdb == .unavailable && unavailable.biography == "Server bio")

        let empty = PeopleService(catalog: catalog, cache: cache, http: .stubbed { _ in Self.json(#"{"results":[]}"#) }, secrets: backend, tmdbBase: Self.base)
        #expect(await empty.personDetails(id, name: "Tom Hanks", from: nil, language: "en-US").tmdb == .notFound)

        let freshCache = try MetadataCache(path: nil)
        let other = Catalog(cache: freshCache, ttlSecs: 60)
        await other.add(FakeProvider(descriptor: d, person: PersonInfo(id: id, name: "Tom Hanks", externalIds: ExternalIds(tmdb: "31"))))
        let known = PeopleService(catalog: other, cache: freshCache, http: .stubbed { _ in Self.json(#"{"id":31,"name":"Tom Hanks","biography":"TMDB bio"}"#) }, secrets: backend, tmdbBase: Self.base)
        let used = await known.personDetails(id, name: "Tom Hanks", from: nil, language: "fr-FR")
        #expect(used.tmdb == .used && used.biography == "TMDB bio", "a server-known TMDB id skips the search")
    }
}
