import Testing
import Foundation
import Synchronization
import FlickCore
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickUI

/// A clock that only moves when the test says so: the debounce is checked without sleeping.
final class ManualClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private struct Sleeper { var id: Int; var deadline: Instant; var continuation: CheckedContinuation<Void, any Error> }
    private struct State { var now = Instant(offset: .zero); var next = 0; var sleepers: [Sleeper] = [] }
    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    /// Sleeps still waiting for their time.
    var pending: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = state.withLock { s -> Int in s.next += 1; return s.next }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                // Cancelled before it was listed: the cancel handler had nothing to remove.
                if Task.isCancelled { return c.resume(throwing: CancellationError()) }
                let fire = state.withLock { s -> Bool in
                    if deadline <= s.now { return true }
                    s.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: c))
                    return false
                }
                if fire { c.resume() }
            }
        } onCancel: {
            let found = state.withLock { s -> Sleeper? in
                guard let at = s.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return s.sleepers.remove(at: at)
            }
            found?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { s -> [Sleeper] in
            s.now = s.now.advanced(by: duration)
            let due = s.sleepers.filter { $0.deadline <= s.now }
            s.sleepers.removeAll { $0.deadline <= s.now }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }
}

@MainActor @Suite struct SearchModelTests {
    private static func movie(_ key: String, in server: ServerDescriptor) -> MediaItem {
        MediaItem(id: ItemRef(server: server.id, key: key), kind: .movie, title: "Movie \(key)")
    }

    private func fixture(search: [MediaItem]? = nil, genres: [String]? = ["Action", "Drama"], byGenre: [MediaItem]? = nil)
        async throws -> (model: SearchModel, provider: FakeProvider, clock: ManualClock) {
        let descriptor = FakeProvider.makeDescriptor(name: "home")
        let provider = FakeProvider(descriptor: descriptor, search: search ?? [Self.movie("1", in: descriptor)], genres: genres, byGenre: byGenre)
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let clock = ManualClock()
        return (SearchModel(catalog: catalog, clock: clock), provider, clock)
    }

    /// Lets the model's debounce task reach its sleep.
    private func waitForSleep(_ clock: ManualClock, count: Int = 1) async {
        for _ in 0..<1000 where clock.pending < count { await Task.yield() }
    }

    @Test func typingQuicklySendsOneSearchForTheLastTerm() async throws {
        let f = try await fixture()
        f.model.term = "bl"
        await waitForSleep(f.clock)
        f.clock.advance(by: .milliseconds(100))
        f.model.term = "bla"
        f.clock.advance(by: .milliseconds(100))
        f.model.term = "blade"
        await waitForSleep(f.clock)
        #expect(f.clock.pending == 1, "a new keystroke cancels the wait before it")
        f.clock.advance(by: SearchModel.debounce - .milliseconds(1))
        for _ in 0..<50 { await Task.yield() }
        #expect(f.provider.callCount("search") == 0, "nothing is sent before the pause is over")
        f.clock.advance(by: .milliseconds(1))
        await f.model.idle()
        #expect(f.provider.callCount("search") == 1)
        #expect(f.model.query == "blade")
        #expect(f.model.results?.map(\.title) == ["Movie 1"])
    }

    @Test func emptyTermShowsGenresAndSendsNoSearch() async throws {
        let f = try await fixture()
        await f.model.loadDiscover()
        #expect(f.model.showsGenres)
        #expect(f.model.movieGenres == ["Action", "Drama"])
        f.model.term = "   "
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        #expect(f.provider.callCount("search") == 0)
        #expect(f.model.results == nil)
        #expect(f.model.showsGenres)
    }

    /// A first show that failed (a server down, or not connected yet) is asked again next time.
    @Test func discoveryIsAskedAgainAfterAFailedShow() async throws {
        let f = try await fixture()
        f.provider.error = .network("down")
        await f.model.loadDiscover()
        #expect(f.model.movieGenres.isEmpty)
        f.provider.error = nil
        await f.model.loadDiscover()
        #expect(f.model.movieGenres == ["Action", "Drama"])
        await f.model.loadDiscover()
        #expect(f.provider.callCount("genres") == 4, "once it worked it is not asked again (two kinds per show)")
    }

    @Test func oneLetterIsNotSearched() async throws {
        let f = try await fixture()
        f.model.term = "a"
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        #expect(f.provider.callCount("search") == 0)
        #expect(f.model.showsGenres)
    }

    @Test func clearingTheTermBringsTheGenresBack() async throws {
        let f = try await fixture()
        f.model.term = "blade"
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        #expect(f.model.results != nil)
        #expect(!f.model.showsGenres)
        f.model.term = ""
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        #expect(f.model.results == nil)
        #expect(f.model.showsGenres)
    }

    @Test func aTermThatOnlyGainsASpaceKeepsItsSearch() async throws {
        let f = try await fixture()
        f.model.term = "blade"
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        f.model.term = "blade "
        await waitForSleep(f.clock)
        f.clock.advance(by: SearchModel.debounce)
        await f.model.idle()
        #expect(f.provider.callCount("search") == 1, "the same words are not asked twice")
        #expect(f.model.results?.count == 1)
    }

    @Test func aServerThatFailsIsReportedNotHidden() async throws {
        let descriptor = FakeProvider.makeDescriptor(name: "Seoflix")
        let provider = FakeProvider(descriptor: descriptor, error: .network("down"))
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let clock = ManualClock()
        let model = SearchModel(catalog: catalog, clock: clock)
        model.term = "blade"
        await waitForSleep(clock)
        clock.advance(by: SearchModel.debounce)
        await model.idle()
        #expect(model.results?.isEmpty == true)
        #expect(model.issues.map(\.name) == ["Seoflix"])
    }

    /// The demo's fixed content (`SearchDemo`): a typed term finds its titles, without any server.
    @Test func fixedContentFindsTheTypedTermInItsTitles() async {
        let server = ServerID()
        let titles = ["Moon", "Arrival", "Blue Moon"].enumerated().map {
            MediaItem(id: ItemRef(server: server, key: "\($0.offset)"), kind: .movie, title: $0.element)
        }
        let model = SearchModel(genres: [], series: [], searchable: titles)
        model.term = "moon"
        await model.idle()
        #expect(model.results?.map(\.title) == ["Moon", "Blue Moon"])
        model.term = "m"
        await model.idle()
        #expect(model.results == nil, "one letter finds nothing")
    }

    @Test func aGenreCoverIsADrawnPosterOfThatGenreAndIsKept() async throws {
        let descriptor = FakeProvider.makeDescriptor(name: "home")
        let id = ItemRef(server: descriptor.id, key: "9")
        let withPoster = MediaItem(id: id, kind: .movie, title: "P", images: ImageSet(poster: ImageRef(item: id, kind: .poster, tag: "t")))
        let f = try await fixture(byGenre: [Self.movie("1", in: descriptor), withPoster])
        let first = await f.model.cover(.movie, "Action")
        #expect(first == withPoster.images.poster, "a title without a poster is passed over")
        let again = await f.model.cover(.movie, "Action")
        #expect(again == first)
        #expect(f.provider.callCount("byGenre") == 1, "drawn once per session")
    }

    @Test func genrePagesAskTheNextOffsetAndStopOnAShortPage() async throws {
        let descriptor = FakeProvider.makeDescriptor(name: "home")
        let f = try await fixture(byGenre: (0..<5).map { Self.movie("\($0)", in: descriptor) })
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(f.provider)
        let grid = GenreGridModel(kind: .movie, genre: "Action", catalog: catalog)
        await grid.loadMore()
        #expect(grid.items.count == 5)
        #expect(!grid.hasMore, "a page shorter than the limit is the last one")
        await grid.loadMore()
        #expect(f.provider.callCount("byGenre") == 1)
    }
}
