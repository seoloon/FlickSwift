import Foundation
import Testing
@testable import FlickCore

@Test func homeRowKindIsTaggedByType() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    func text(_ kind: HomeRowKind) throws -> String { String(decoding: try encoder.encode(kind), as: UTF8.self) }
    #expect(try text(.continueWatching) == #"{"type":"continueWatching"}"#)
    #expect(try text(.liveTVOnNow) == #"{"type":"liveTvOnNow"}"#)
    #expect(try text(.recentlyAdded(library: nil)) == #"{"library":null,"type":"recentlyAdded"}"#)
    #expect(try text(.custom(key: "hub.x")) == #"{"key":"hub.x","type":"custom"}"#)
    let library = ItemRef(server: ServerID(), key: "7")
    let back = try JSONDecoder().decode(HomeRowKind.self, from: encoder.encode(HomeRowKind.recentlyAdded(library: library)))
    #expect(back == .recentlyAdded(library: library))
}

@Test func queriesFillTheirOptionalFields() throws {
    let q = try JSONDecoder().decode(ItemQuery.self, from: Data(#"{"kinds":["movie"],"limit":50}"#.utf8))
    #expect(q == ItemQuery(parent: nil, kinds: [.movie], limit: 50))
    #expect(q.filter == ItemFilter() && q.sort == .title && q.order == .ascending && q.start == 0)
    let g = try JSONDecoder().decode(GenreQuery.self, from: Data(#"{"kind":"series","genre":"Drama","limit":20}"#.utf8))
    #expect(g == GenreQuery(kind: .series, genre: "Drama", limit: 20))
    let f = try JSONDecoder().decode(ItemFilter.self, from: Data(#"{"favoritesOnly":true}"#.utf8))
    #expect(f == ItemFilter(favoritesOnly: true))
}

@Test func anEmptyPageCountsZero() {
    let page = Page<MediaItem>.empty
    #expect(page.items.isEmpty && page.start == 0 && page.total == 0)
}
