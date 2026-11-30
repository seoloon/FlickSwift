import Testing
import Foundation
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

private func tempCache() throws -> ImageCache {
    try ImageCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), maxBytes: 1 << 24)
}

private func setup(url: String, headers: [String: String] = [:]) async throws -> (Catalog, FakeProvider, ImageRef) {
    let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 60)
    let provider = FakeProvider()
    provider.configure { $0.imageURL = URL(string: url); $0.authHeaders = headers }
    await catalog.add(provider)
    return (catalog, provider, ImageRef(item: ItemRef(server: provider.descriptor.id, key: "1"), kind: .poster, tag: "t"))
}

@Test func loaderServesFromCacheWithoutNetwork() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://fake.local/img")
    try await cache.put(cacheKey(ref, size: .card), data: Data([1, 2, 3]))
    let (client, session) = HTTPClient.recordingStub { _ in (500, [:], Data()) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    let data = try await loader.data(ref, size: .card)
    #expect(data == Data([1, 2, 3]))
    #expect(session.requests.isEmpty)
}

@Test func loaderFetchesWithAuthHeadersThenCaches() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://fake.local/img", headers: ["X-Token": "abc"])
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], Data([9, 9])) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    #expect(try await loader.data(ref, size: .card) == Data([9, 9]))
    #expect(try await loader.data(ref, size: .card) == Data([9, 9]))
    #expect(session.requests.count == 1)
    #expect(session.requests[0].value(forHTTPHeaderField: "X-Token") == "abc")
    #expect(cache.get(cacheKey(ref, size: .card)) == Data([9, 9]))
}

@Test func loaderWithholdsAuthHeadersFromForeignHost() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://elsewhere.example/img", headers: ["X-Token": "abc"])
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], Data([1])) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    _ = try await loader.data(ref, size: .card)
    #expect(session.requests[0].value(forHTTPHeaderField: "X-Token") == nil)
}

/// Same host is not enough: plain HTTP or another port is another origin.
@Test func loaderWithholdsAuthHeadersFromAnotherSchemeOrPort() async throws {
    for url in ["https://fake.local/img", "http://fake.local:8096/img"] {
        let (catalog, _, ref) = try await setup(url: url, headers: ["X-Token": "abc"])
        let (client, session) = HTTPClient.recordingStub { _ in (200, [:], Data([1])) }
        let loader = ImageLoader(cache: try tempCache(), catalog: catalog, http: client)
        _ = try await loader.data(ref, size: .card)
        #expect(session.requests[0].value(forHTTPHeaderField: "X-Token") == nil, "\(url)")
    }
}

@Test func loaderRefusesAPictureLargerThanTheCap() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://fake.local/img")
    let big = Data(count: ImageLoader.maxBytes + 1)
    let (client, _) = HTTPClient.recordingStub { _ in (200, [:], big) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    await #expect(throws: FlickError.self) { _ = try await loader.data(ref, size: .card) }
    #expect(cache.get(cacheKey(ref, size: .card)) == nil, "never cached")

    let (declared, _) = HTTPClient.recordingStub { _ in (200, ["Content-Length": String(ImageLoader.maxBytes + 1)], Data([1])) }
    let early = ImageLoader(cache: cache, catalog: catalog, http: declared)
    await #expect(throws: FlickError.self) { _ = try await early.data(ref, size: .card) }
}

@Test func loaderPaletteIsMemoised() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://fake.local/img")
    let png = solidPNG(red: 10, green: 200, blue: 10)
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], png) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    let a = try await loader.palette(ref)
    let b = try await loader.palette(ref)
    #expect(a.base == b.base)
    #expect(session.requests.count == 1)
}

@Test func avatarIsFetchedWithoutCredentialsThenServedFromTheCache() async throws {
    let cache = try tempCache()
    let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 60)
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], Data([7, 7, 7])) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    let url = URL(string: "http://home.local/Users/u/Images/Primary?tag=t")!
    #expect(try await loader.avatar(url) == Data([7, 7, 7]))
    #expect(try await loader.avatar(url) == Data([7, 7, 7]))
    #expect(session.requests.count == 1)
    #expect(session.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(cache.get(avatarCacheKey(url)) == Data([7, 7, 7]))
}

@Test func tmdbPaletteLoadsTheW185PhotoOnceAndCachesItUnderTheTMDBKey() async throws {
    let cache = try tempCache()
    let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 60)
    let png = solidPNG(red: 10, green: 200, blue: 10)
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], png) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    let a = try await loader.tmdbPalette(path: "/abc.jpg")
    let b = try await loader.tmdbPalette(path: "/abc.jpg")
    #expect(a == b && !a.colors.isEmpty)
    #expect(session.requests.map { $0.url?.absoluteString } == ["https://image.tmdb.org/t/p/w185/abc.jpg"])
    #expect(session.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    #expect(cache.get(tmdbCacheKey(URL(string: "https://image.tmdb.org/t/p/w185/abc.jpg")!)) == png)
    await #expect(throws: FlickError.self) { _ = try await loader.tmdbPalette(path: "/../x.jpg") }
}

/// A download's own picture (`LocalLibrary`, at `file:///`) is read from disk: no request, no second copy.
@Test func loaderReadsADownloadsPictureFromDisk() async throws {
    let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 60)
    var local = FakeProvider.makeDescriptor(name: "Local")
    local.baseURL = URL(string: "file:///")!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data([4, 2]).write(to: file)
    let provider = FakeProvider(descriptor: local)
    provider.configure { $0.imageURL = file }
    await catalog.add(provider)
    let cache = try tempCache()
    let (client, session) = HTTPClient.recordingStub { _ in (500, [:], Data()) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    let ref = ImageRef(item: ItemRef(server: local.id, key: "1"), kind: .poster, tag: "poster")
    #expect(try await loader.data(ref, size: .large) == Data([4, 2]))
    #expect(session.requests.isEmpty)
    #expect(cache.get(cacheKey(ref, size: .large)) == nil, "not cached twice")
}

/// A card scrolled away gives its picture up: nobody else waiting, the download stops and is forgotten
/// (the stub never answers, so a download left running would hold the waiter until the client's timeout).
@Test func theLastWaiterGivingUpCancelsTheDownload() async throws {
    let (catalog, _, ref) = try await setup(url: "http://fake.local/img")
    let (client, session) = HTTPClient.recordingStub { _ in throw StubNoAnswer() }
    let loader = ImageLoader(cache: try tempCache(), catalog: catalog, http: client)
    let first = Task { try await loader.data(ref, size: .card) }
    while session.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    first.cancel()
    await #expect(throws: (any Error).self) { try await first.value }
    let again = Task { try await loader.data(ref, size: .card) }
    while session.requests.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
    again.cancel()
    _ = try? await again.value
}
