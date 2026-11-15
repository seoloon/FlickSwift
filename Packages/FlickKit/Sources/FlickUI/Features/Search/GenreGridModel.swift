import Foundation
import Observation
import FlickCore
import FlickCatalog

/// The titles of one genre, movies or series (never mixed), A to Z, a page
/// at a time behind "Load More". Port of the data side of `GenreGrid.tsx`.
@MainActor @Observable
final class GenreGridModel {
    /// Per server: with several servers a page holds up to this many from each.
    nonisolated static let page = 60

    let kind: ItemKind
    let genre: String
    private(set) var items: [MediaItem] = []
    private(set) var issues: [ServerIssue] = []
    private(set) var loading = false
    /// False until the first page answers.
    private(set) var loaded = false
    /// A full page may be followed by another.
    private(set) var hasMore = false

    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private var pages = 0

    init(kind: ItemKind, genre: String, catalog: Catalog) {
        self.kind = kind
        self.genre = genre
        self.catalog = catalog
    }

    /// Fixed content (debug demo, previews): `loadMore()` does nothing.
    init(kind: ItemKind, genre: String, items: [MediaItem], hasMore: Bool = false) {
        self.kind = kind
        self.genre = genre
        self.catalog = nil
        self.items = items
        self.loaded = true
        self.hasMore = hasMore
    }

    var noun: String { kind == .series ? L("TV shows") : L("movies") }

    /// Asks for the next page unless one is on its way or the end is reached.
    func loadMore() async {
        guard let catalog, !loading, !loaded || hasMore else { return }
        loading = true
        let answer = await catalog.byGenre(GenreQuery(kind: kind, genre: genre, sort: .title, order: .ascending,
                                                      start: pages * Self.page, limit: Self.page))
        guard !Task.isCancelled else { loading = false; return }
        pages += 1
        // A shifting list may repeat a title: keep the first.
        var seen = Set(items.map(\.id))
        items.append(contentsOf: answer.data.filter { seen.insert($0.id).inserted })
        // The desktop shows the first page's notice: later pages only add titles.
        if pages == 1 { issues = answer.issues }
        hasMore = answer.data.count >= Self.page
        loaded = true
        loading = false
    }
}
