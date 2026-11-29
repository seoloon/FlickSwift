import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickUI

/// Pull to refresh: a title's page reads the server again, a grid starts over,
/// and a failure keeps what is on screen.
@MainActor @Suite struct RefreshTests {
    private func detail() async throws -> (DetailModel, FakeProvider) {
        let descriptor = FakeProvider.makeDescriptor(name: "home")
        let id = ItemRef(server: descriptor.id, key: "42")
        let provider = FakeProvider(descriptor: descriptor, item: MediaItem(id: id, kind: .movie, title: "Arrival"))
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        return (DetailModel(id: id, catalog: catalog, servers: { [descriptor] }), provider)
    }

    @Test func refreshForgetsTheCachedItem() async throws {
        let (model, provider) = try await detail()
        await model.load()
        await model.load()
        #expect(provider.callCount("item") == 1, "the second load is served from the cache")
        await model.refresh()
        #expect(provider.callCount("item") == 2)
    }

    @Test func aFailedRefreshKeepsThePage() async throws {
        let (model, provider) = try await detail()
        await model.load()
        let before = model.item
        provider.error = .network("down")
        await model.refresh()
        #expect(model.item == before)
        #expect(model.notice != nil)
        #expect(model.loadError == nil)
    }

    @Test func gridRefreshStartsOver() async throws {
        let provider = FakeProvider()
        let server = provider.descriptor.id
        let items = (0..<300).map { MediaItem(id: ItemRef(server: server, key: "\($0)"), kind: .movie, title: "Movie \($0)") }
        provider.configure { $0.itemsByKind = [.movie: items] }
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let model = LibraryGridModel(catalog: catalog, library: ItemRef(server: server, key: "lib"), kinds: [.movie])
        await model.loadMore()
        await model.loadMore()
        #expect(model.items.count == 240)
        await model.refresh()
        #expect(model.items.count == LibraryGridModel.limit, "only the first page is kept")
        #expect(provider.itemQueries.last?.start == 0)
    }

    @Test func aFailedHomeRefreshKeepsTheRows() async throws {
        let provider = FakeProvider()
        let item = MediaItem(id: ItemRef(server: provider.descriptor.id, key: "1"), kind: .movie, title: "Arrival")
        provider.configure { $0.homeRows = [HomeRow(kind: .popular, title: "Popular", items: [item])] }
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let model = HomeModel(catalog: catalog)
        await model.load()
        #expect(model.rows.count == 1)
        provider.error = .network("down")
        await model.load()
        #expect(model.rows.count == 1, "the page is kept")
        #expect(!model.issues.isEmpty)
    }
}
