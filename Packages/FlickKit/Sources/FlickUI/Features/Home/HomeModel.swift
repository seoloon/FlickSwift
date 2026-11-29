import Foundation
import Observation
import FlickCore
import FlickCatalog

/// Small seeded PRNG (mulberry32), so a lineup is stable for its seed.
/// Same arithmetic as the desktop's `random(seed)` on 32-bit integers.
struct Mulberry32 {
    private var t: UInt32

    init(seed: UInt32) { t = seed }

    /// The next value in `0..<1`.
    mutating func next() -> Double {
        t = t &+ 0x6d2b79f5
        var r = (t ^ (t >> 15)) &* (1 | t)
        r = (r &+ ((r ^ (r >> 7)) &* (61 | r))) ^ r
        return Double(r ^ (r >> 14)) / 4_294_967_296
    }
}

/// What Home shows: the server's shelves, then the recommendations, and the
/// featured lineup drawn from the shelves. Port of the data side of `Home.tsx`.
@MainActor @Observable
final class HomeModel {
    /// One draw per launch: coming back to Home keeps the same lineup, the
    /// next launch brings a new one.
    static let sessionSeed = UInt32.random(in: 0..<(1 << 31))

    nonisolated static let maxSlides = 6
    nonisolated static let maxPerRow = 2

    private(set) var rows: [HomeRow] = []
    private(set) var recommendations: [HomeRow] = []
    private(set) var featured: [MediaItem] = []
    private(set) var issues: [ServerIssue] = []
    /// False until the first answer; a reload keeps what is shown meanwhile.
    private(set) var loaded = false

    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let seed: UInt32

    init(catalog: Catalog, seed: UInt32 = HomeModel.sessionSeed) {
        self.catalog = catalog
        self.seed = seed
    }

    /// Fixed content (debug demo, previews): `load()` does nothing.
    init(rows: [HomeRow], recommendations: [HomeRow] = [], seed: UInt32 = HomeModel.sessionSeed) {
        self.catalog = nil
        self.seed = seed
        self.rows = rows
        self.recommendations = recommendations
        self.featured = Self.pickFeatured(rows: rows, seed: seed)
        self.loaded = true
    }

    /// Reads the shelves, which show as soon as they are there; the
    /// recommendations (several requests) follow.
    func load() async {
        guard let catalog else { return }
        let home = await catalog.home()
        guard !Task.isCancelled else { return }
        // Every server failed on a reload: keep what is shown, say why.
        let failed = home.data.isEmpty && !home.issues.isEmpty && loaded
        if !failed {
            rows = home.data
            featured = Self.pickFeatured(rows: home.data, seed: seed)
        }
        issues = home.issues
        loaded = true
        let found = await catalog.recommendations()
        guard !Task.isCancelled else { return }
        if !(found.data.isEmpty && !found.issues.isEmpty) { recommendations = found.data }
        for issue in found.issues where !issues.contains(where: { $0.server == issue.server }) { issues.append(issue) }
    }

    nonisolated static func isResume(_ row: HomeRow) -> Bool {
        switch row.kind {
        case .continueWatching, .nextUp: true
        default: false
        }
    }

    private struct Candidate {
        var item: MediaItem
        var row: Int
        var key: Double
        var order: Int
    }

    /// Featured titles, drawn at random: unwatched films and series with a
    /// backdrop, from the discovery rows (resume rows already have their
    /// shelf), at most two per row so the lineup mixes libraries and
    /// servers. Falls back to anything with a backdrop when the libraries
    /// are nearly all watched.
    nonisolated static func pickFeatured(rows: [HomeRow], seed: UInt32) -> [MediaItem] {
        var rng = Mulberry32(seed: seed)
        var seen = Set<ItemRef>()
        var pool: [Candidate] = []
        var fallback: [Candidate] = []
        var order = 0
        for (r, row) in rows.enumerated() {
            for item in row.items {
                guard item.images.backdrop != nil, seen.insert(item.id).inserted else { continue }
                let entry = Candidate(item: item, row: r, key: rng.next(), order: order)
                order += 1
                let discovery = !isResume(row)
                if discovery, !item.user.played, item.kind == .movie || item.kind == .series { pool.append(entry) } else { fallback.append(entry) }
            }
        }

        // Every pass enforces the per-row cap with its own counts (the desktop's
        // `draw` takes a fresh map per call): the lifted pass allows two more
        // per row, and the fallback is capped too.
        var out: [MediaItem] = []
        func draw(_ candidates: [Candidate]) {
            var perRow: [Int: Int] = [:]
            for c in candidates.sorted(by: { ($0.key, $0.order) < ($1.key, $1.order) }) {
                if out.count >= maxSlides { break }
                let n = perRow[c.row, default: 0]
                if n >= maxPerRow { continue }
                perRow[c.row] = n + 1
                out.append(c.item)
            }
        }
        draw(pool)
        // Too few after the per-row cap: another pass over the rest, then the fallback.
        if out.count < maxSlides { draw(pool.filter { c in !out.contains { $0.id == c.item.id } }) }
        if out.count < maxSlides { draw(fallback) }
        return out
    }
}

#if DEBUG
extension HomeModel {
    /// `-FlickShowcase`: the catalogue's shelves and its own carousel picks
    /// (none: drawn from the shelves as usual).
    convenience init(rows: [HomeRow], featured: [MediaItem], seed: UInt32) {
        self.init(rows: rows, seed: seed)
        if !featured.isEmpty { self.featured = featured }
    }
}
#endif
