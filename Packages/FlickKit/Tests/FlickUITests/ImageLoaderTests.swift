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
    #expect(await cache.get(cacheKey(ref, size: .card)) == Data([9, 9]))
}

@Test func loaderWithholdsAuthHeadersFromForeignHost() async throws {
    let cache = try tempCache()
    let (catalog, _, ref) = try await setup(url: "http://elsewhere.example/img", headers: ["X-Token": "abc"])
    let (client, session) = HTTPClient.recordingStub { _ in (200, [:], Data([1])) }
    let loader = ImageLoader(cache: cache, catalog: catalog, http: client)
    _ = try await loader.data(ref, size: .card)
    #expect(session.requests[0].value(forHTTPHeaderField: "X-Token") == nil)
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
