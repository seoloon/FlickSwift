import Testing
import Foundation
import FlickCore
@testable import FlickUI

@Suite struct HomeModelTests {
    private static let server = ServerID()

    private static func item(_ key: String, kind: ItemKind = .movie, backdrop: Bool = true, played: Bool = false) -> MediaItem {
        let id = ItemRef(server: server, key: key)
        return MediaItem(id: id, kind: kind, title: "Title \(key)",
                         images: backdrop ? ImageSet(backdrop: ImageRef(item: id, kind: .backdrop, tag: "t")) : ImageSet(),
                         user: UserState(played: played))
    }

    private static func row(_ kind: HomeRowKind, _ prefix: String, _ count: Int, played: Bool = false) -> HomeRow {
        HomeRow(kind: kind, title: prefix, items: (0..<count).map { item("\(prefix)\($0)", played: played) })
    }

    @Test func pickFeaturedIsStableForASeed() {
        let rows = [Self.row(.recentlyAdded(library: nil), "a", 8), Self.row(.popular, "b", 8), Self.row(.recommended, "c", 8)]
        let first = HomeModel.pickFeatured(rows: rows, seed: 42)
        #expect(first == HomeModel.pickFeatured(rows: rows, seed: 42))
        #expect(first.count == 6)
        #expect(first != HomeModel.pickFeatured(rows: rows, seed: 43))
    }

    @Test func pickFeaturedTakesAtMostTwoPerRowThenLiftsTheCap() {
        let many = [Self.row(.recentlyAdded(library: nil), "a", 8), Self.row(.popular, "b", 8), Self.row(.recommended, "c", 8)]
        let picked = HomeModel.pickFeatured(rows: many, seed: 7)
        for prefix in ["a", "b", "c"] { #expect(picked.filter { $0.title.hasPrefix("Title \(prefix)") }.count == 2) }

        // One row only: two per pass, and the second pass lifts the first count: 4 slides, as on the desktop.
        let one = HomeModel.pickFeatured(rows: [Self.row(.popular, "a", 10)], seed: 7)
        #expect(one.count == 4)
        #expect(Set(one.map(\.id)).count == 4)
    }

    @Test func pickFeaturedCapsTheFallbackToo() {
        let watched = Self.row(.popular, "w", 10, played: true)
        #expect(HomeModel.pickFeatured(rows: [watched], seed: 7).count == 2)
        let two = HomeModel.pickFeatured(rows: [watched, Self.row(.recentlyAdded(library: nil), "x", 10, played: true)], seed: 7)
        #expect(two.count == 4)
    }

    @Test func pickFeaturedSkipsResumeRowsAndWatchedTitlesFirst() {
        let resume = Self.row(.continueWatching, "r", 4)
        let next = Self.row(.nextUp, "n", 4)
        let watched = Self.row(.popular, "w", 3, played: true)
        let fresh = Self.row(.recentlyAdded(library: nil), "f", 2)
        let picked = HomeModel.pickFeatured(rows: [resume, next, watched, fresh], seed: 1)
        // Unwatched discovery titles come first, in whatever order.
        #expect(Set(picked.prefix(2).map(\.title)) == ["Title f0", "Title f1"])
        // The fallback then completes the lineup (watched, then resume rows).
        #expect(picked.count == 6)
        // A series episode is not eligible for the main pool either.
        let episode = HomeRow(kind: .popular, title: "e", items: [Self.item("ep", kind: .episode), Self.item("m")])
        #expect(HomeModel.pickFeatured(rows: [episode], seed: 1).first?.title == "Title m")
    }

    @Test func pickFeaturedNeedsABackdrop() {
        let row = HomeRow(kind: .popular, title: "p", items: [Self.item("a", backdrop: false), Self.item("b"), Self.item("c", backdrop: false)])
        #expect(HomeModel.pickFeatured(rows: [row], seed: 3).map(\.title) == ["Title b"])
        #expect(HomeModel.pickFeatured(rows: [], seed: 3).isEmpty)
    }

    @Test func mulberry32MatchesTheDesktopSequence() {
        // Reference values from the desktop's `random(seed)` (mulberry32).
        var rng = Mulberry32(seed: 1)
        #expect(Int(rng.next() * 1_000_000) == 627_073)
    }
}
