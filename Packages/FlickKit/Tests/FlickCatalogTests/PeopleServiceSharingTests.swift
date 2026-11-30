import Foundation
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

/// A person page asks for the server's half and the TMDB half at once: the server is asked once.
@MainActor @Test func aPersonPageAsksTheServerOnce() async throws {
    let cache = try MetadataCache(path: nil)
    let catalog = Catalog(cache: cache, ttlSecs: 60)
    let d = FakeProvider.makeDescriptor()
    let id = ItemRef(server: d.id, key: "p1")
    let provider = FakeProvider(descriptor: d, delay: .milliseconds(100), person: PersonInfo(id: id, name: "Tom Hanks", overview: "Server bio"))
    await catalog.add(provider)
    let people = PeopleService(catalog: catalog, cache: cache, http: .stubbed { _ in (500, [:], Data()) },
                               secrets: MemoryBackend(), tmdbBase: URL(string: "http://tmdb.test/3/")!)
    async let basics = people.personServer(id, name: "Tom Hanks")
    async let details = people.personDetails(id, name: "Tom Hanks", from: nil, language: "en-US")
    let (a, b) = await (basics, details)
    #expect(a.biography == "Server bio" && b.biography == "Server bio")
    #expect(provider.callCount("person") == 1)
}
