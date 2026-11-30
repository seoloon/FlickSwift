import Foundation
import Observation
import FlickCore
import FlickCatalog

/// "All" or "Unwatched": the grid's filter control.
enum LibraryFilter: Hashable, Sendable { case all, unplayed }

/// What a library's grid shows, a page at a time. Port of the data side of
/// `LibraryGrid.tsx`: pages of `limit` titles, in increasing `start`, until
/// the server's total is reached. Changing the sort or the filter starts over.
@MainActor @Observable
final class LibraryGridModel {
    static let limit = 120

    private(set) var items: [MediaItem] = []
    /// Unknown until the first page answers.
    private(set) var total: Int?
    private(set) var error: String?
    private(set) var loading = false

    var sort: SortBy = .title { didSet { if sort != oldValue { restart() } } }
    var filter: LibraryFilter = .all { didSet { if filter != oldValue { restart() } } }

    /// Titles A to Z, everything else best or latest first, as on the desktop.
    var order: FlickCore.SortOrder { sort == .title ? .ascending : .descending }

    /// Done once the server's offset reaches the total (not `items.count`: repeated titles are dropped).
    var isComplete: Bool { total.map { nextStart >= $0 } ?? false }

    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let library: ItemRef
    @ObservationIgnored private let kinds: [ItemKind]
    @ObservationIgnored private var generation = 0
    /// Where the server's next page starts: pages are asked by offset, whatever was dropped as a repeat.
    @ObservationIgnored private var nextStart = 0
    /// The ids in `items`, kept with them: a page is checked for repeats without rebuilding it.
    @ObservationIgnored private var seen: Set<ItemRef> = []

    init(catalog: Catalog, library: ItemRef, kinds: [ItemKind]) {
        self.catalog = catalog
        self.library = library
        self.kinds = kinds
    }

    /// Fixed content (debug demo, previews): `loadMore()` does nothing.
    init(library: ItemRef, items: [MediaItem]) {
        self.catalog = nil
        self.library = library
        self.kinds = []
        self.items = items
        self.seen = Set(items.map(\.id))
        self.total = items.count
        self.nextStart = items.count
    }

    /// Forgets what was loaded; the view asks for the first page again.
    private func restart() {
        generation += 1
        items = []
        seen = []
        nextStart = 0
        total = nil
        error = nil
        loading = false
    }

    /// Asks for the next page unless one is on its way or the end is reached.
    func loadMore() async {
        guard let catalog, !loading, !isComplete else { return }
        loading = true
        error = nil
        let generation = generation
        do {
            let page = try await catalog.items(query(start: nextStart))
            guard generation == self.generation else { return }
            absorb(page)
        } catch {
            guard generation == self.generation else { return }
            // Leaving the screen cancels the request: not a failure to report.
            if !(error is CancellationError), !Task.isCancelled { self.error = errorText(error) }
        }
        loading = false
    }

    /// Pull to refresh: asks for the first page again and replaces what was
    /// loaded with it. A failure keeps the grid and says so.
    func refresh() async {
        guard let catalog else { return }
        generation += 1
        let generation = generation
        loading = true
        error = nil
        do {
            let page = try await catalog.items(query(start: 0))
            guard generation == self.generation else { return }
            items = []
            seen = []
            nextStart = 0
            absorb(page)
        } catch {
            guard generation == self.generation else { return }
            if !(error is CancellationError), !Task.isCancelled { self.error = errorText(error) }
        }
        loading = false
    }

    private func query(start: Int) -> ItemQuery {
        ItemQuery(
            parent: library, kinds: kinds,
            filter: ItemFilter(unplayedOnly: filter == .unplayed),
            sort: sort, order: order, start: start, limit: Self.limit)
    }

    private func absorb(_ page: FlickCore.Page<MediaItem>) {
        // A server whose list shifts between pages may repeat a title: keep the first.
        items.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
        // A short answer without a total, or an empty one, is the end; a
        // full one without a total asks for the next page.
        nextStart = page.start + page.items.count
        total = page.items.isEmpty ? items.count : (page.total ?? (page.items.count < Self.limit ? nextStart : nil))
    }

    /// Retries after a failure.
    func retry() async { await loadMore() }
}
