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
        #expect(f.provider.itemQueries.map(\.start) == [0, 120, 240])
        #expect(f.provider.itemQueries.allSatisfy { $0.limit == 120 })
        #expect(f.model.items.count == 360)
        #expect(f.model.total == 10_000)
    }

    @Test func gridStopsOnceTheTotalIsReached() async throws {
        let f = try await fixture(count: 250)
        for _ in 0..<5 { await f.model.loadMore() }
        #expect(f.provider.itemQueries.map(\.start) == [0, 120, 240])
        #expect(f.model.items.count == 250)
    }

    /// Without a total, only a short page is the end: a full one asks for the next.
    @Test func withoutATotalOnlyAShortPageEndsTheGrid() async throws {
        let f = try await fixture(count: 250)
        f.provider.configure { $0.itemsTotalKnown = false }
        await f.model.loadMore()
        #expect(!f.model.isComplete, "a full page is not the end")
        await f.model.loadMore()
        await f.model.loadMore()
        #expect(f.provider.itemQueries.map(\.start) == [0, 120, 240])
        #expect(f.model.items.count == 250)
        #expect(f.model.isComplete, "the short page is")
        await f.model.loadMore()
        #expect(f.provider.itemQueries.count == 3)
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
        #expect(f.model.items.count == 120)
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
        #expect(f.model.items.count == 120)
        f.provider.configure { $0.error = nil }
        await f.model.loadMore()
        #expect(f.model.error == nil)
        #expect(f.model.items.count == 240)
    }

    @Test func overlappingLoadsIssueOneRequestAndAStaleAnswerIsDiscarded() async throws {
        let f = try await fixture(count: 500)
        f.provider.delay = .milliseconds(150)
        async let a: Void = f.model.loadMore()
        async let b: Void = f.model.loadMore()
        _ = await (a, b)
        #expect(f.provider.itemQueries.count == 1)
        #expect(f.model.items.count == 120)

        // A request in flight when the sort changes answers into the void.
        let stale = Task { await f.model.loadMore() }
        try await Task.sleep(for: .milliseconds(40))
        f.model.sort = .rating
        await stale.value
        #expect(f.model.items.isEmpty)
        #expect(f.model.total == nil)
        await f.model.loadMore()
        #expect(f.model.items.count == 120)
        #expect(f.provider.itemQueries.last?.sort == .rating)
        #expect(f.provider.itemQueries.last?.start == 0)
    }

    @Test func aTitleRepeatedByAShiftingServerIsKeptOnce() async throws {
        let provider = FakeProvider()
        let server = provider.descriptor.id
        func movie(_ k: Int) -> MediaItem { MediaItem(id: ItemRef(server: server, key: "\(k)"), kind: .movie, title: "M\(k)") }
        // The second page starts with ten titles the first one already had.
        provider.configure { $0.itemsByKind = [.movie: (0..<120).map(movie) + (110..<240).map(movie)] }
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let model = LibraryGridModel(catalog: catalog, library: ItemRef(server: server, key: "lib"), kinds: [.movie])
        await model.loadMore()
        await model.loadMore()
        #expect(model.items.count == Set(model.items.map(\.id)).count)
        #expect(model.items.count == 230)
        await model.loadMore()
        #expect(provider.itemQueries.map(\.start) == [0, 120, 240])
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

@MainActor @Suite struct LibraryResolverTests {
    @Test func anUnknownLibraryIsFoundOnTheServersNeverGuessed() async throws {
        let provider = FakeProvider()
        let id = ItemRef(server: provider.descriptor.id, key: "lib")
        provider.configure { $0.libraries = [Library(id: id, name: "Films", kind: .movies)] }
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)

        let found = await LibraryResolver.resolve(id, known: [], catalog: catalog)
        #expect(found == .found(Library(id: id, name: "Films", kind: .movies)))
        #expect(provider.callCount("libraries") == 1)

        let missing = await LibraryResolver.resolve(ItemRef(server: provider.descriptor.id, key: "nope"), known: [], catalog: catalog)
        #expect(missing == .missing)
    }

    @Test func aKnownLibraryNeedsNoRequest() async throws {
        let provider = FakeProvider()
        let id = ItemRef(server: provider.descriptor.id, key: "lib")
        let known = [ServerLibraries(server: provider.descriptor, libraries: [Library(id: id, name: "Shows", kind: .shows)])]
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        #expect(await LibraryResolver.resolve(id, known: known, catalog: catalog) == .found(known[0].libraries[0]))
        #expect(provider.callCount("libraries") == 0)
    }

    @Test func whenEveryServerFailsTheLibraryIsUnreachableNotMissing() async throws {
        let provider = FakeProvider(descriptor: FakeProvider.makeDescriptor(name: "down"), error: .network("connection refused"))
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let outcome = await LibraryResolver.resolve(ItemRef(server: provider.descriptor.id, key: "lib"), known: [], catalog: catalog)
        guard case .unreachable(let why) = outcome else { Issue.record("expected unreachable, got \(outcome)"); return }
        #expect(why.contains("down"))
    }
}
