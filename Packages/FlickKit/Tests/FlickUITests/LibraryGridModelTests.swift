import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickUI

@MainActor @Suite struct LibraryGridModelTests {
    private struct Fixture {
        var model: LibraryGridModel
        var provider: FakeProvider
    }

    private func fixture(count: Int) async throws -> Fixture {
        let provider = FakeProvider()
        let server = provider.descriptor.id
        let items = (0..<count).map { MediaItem(id: ItemRef(server: server, key: "\($0)"), kind: .movie, title: "Movie \($0)") }
        provider.configure { $0.itemsByKind = [.movie: items] }
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let model = LibraryGridModel(catalog: catalog, library: ItemRef(server: server, key: "lib"), kinds: [.movie])
        return Fixture(model: model, provider: provider)
    }

    @Test func gridRequestsPagesOfLimitAndStopsAtTotal() async throws {
        let f = try await fixture(count: 10_000)
        for _ in 0..<3 { await f.model.loadMore() }
        #expect(f.provider.itemQueries.map(\.start) == [0, 60, 120])
        #expect(f.provider.itemQueries.allSatisfy { $0.limit == 60 })
        #expect(f.model.items.count == 180)
        #expect(f.model.total == 10_000)
    }

    @Test func gridStopsOnceTheTotalIsReached() async throws {
        let f = try await fixture(count: 130)
        for _ in 0..<5 { await f.model.loadMore() }
        #expect(f.provider.itemQueries.map(\.start) == [0, 60, 120])
        #expect(f.model.items.count == 130)
    }

    @Test func changingSortRestartsFromZero() async throws {
        let f = try await fixture(count: 500)
        await f.model.loadMore()
        await f.model.loadMore()
        f.model.sort = .rating
        #expect(f.model.items.isEmpty)
        #expect(f.model.total == nil)
        await f.model.loadMore()
        let last = try #require(f.provider.itemQueries.last)
        #expect(last.start == 0)
        #expect(last.sort == .rating)
        #expect(last.order == .descending)
        #expect(f.model.items.count == 60)
    }

    @Test func changingFilterRestartsFromZero() async throws {
        let f = try await fixture(count: 500)
        await f.model.loadMore()
        f.model.filter = .unplayed
        await f.model.loadMore()
        let last = try #require(f.provider.itemQueries.last)
        #expect(last.start == 0)
        #expect(last.filter.unplayedOnly)
        #expect(last.order == .ascending)
    }

    @Test func aFailedPageKeepsWhatIsShownAndCanBeRetried() async throws {
        let f = try await fixture(count: 500)
        await f.model.loadMore()
        f.provider.configure { $0.error = FlickError.invalid("boom") }
        await f.model.loadMore()
        #expect(f.model.error != nil)
        #expect(f.model.items.count == 60)
        f.provider.configure { $0.error = nil }
        await f.model.loadMore()
        #expect(f.model.error == nil)
        #expect(f.model.items.count == 120)
    }
}

@Suite struct LibrariesGroupingTests {
    private static func lib(_ name: String, _ kind: LibraryKind) -> Library {
        Library(id: ItemRef(server: ServerID(), key: name), name: name, kind: kind)
    }

    @Test func librariesAreGroupedByServerAndFilteredByKind() {
        let a = ServerLibraries(server: FakeProvider.makeDescriptor(name: "a"), libraries: [Self.lib("m", .movies), Self.lib("s", .shows)])
        let b = ServerLibraries(server: FakeProvider.makeDescriptor(name: "b"), libraries: [Self.lib("x", .music)])
        #expect(LibrariesView.groups([a, b], kind: nil).count == 2)
        let movies = LibrariesView.groups([a, b], kind: .movies)
        #expect(movies.count == 1)
        #expect(movies[0].libraries.map(\.name) == ["m"])
    }
}
