import Foundation
import FlickCore

/// Cross-server merging rules.
public enum Merge {
    /// A title the person watched, from which to look for similar ones.
    public struct Seed: Hashable, Sendable {
        public var id: ItemRef
        public var title: String

        public init(id: ItemRef, title: String) {
            self.id = id
            self.title = title
        }
    }

    /// `a > b` for optional dates, `nil` being older than any date.
    private static func isLater(_ a: Date?, than b: Date?) -> Bool {
        switch (a, b) {
        case let (a?, b?): a > b
        case (.some, .none): true
        default: false
        }
    }

    /// Collapses items that are the same title on different servers (matched by
    /// IMDb/TMDb/TVDB id and kind). The first occurrence wins and records the
    /// others in `alternates`; items without external ids are never merged.
    public static func dedupe(_ items: [MediaItem]) -> [MediaItem] {
        var out: [MediaItem] = []
        out.reserveCapacity(items.count)
        for item in items {
            let dup = out.firstIndex {
                $0.kind == item.kind
                    && $0.id.server != item.id.server
                    && !item.externalIds.isEmpty
                    && $0.externalIds.matches(item.externalIds)
            }
            if let dup {
                out[dup].alternates.append(item.id)
                // Resume from whichever server has the most recent progress.
                if isLater(item.user.lastPlayed, than: out[dup].user.lastPlayed) {
                    out[dup].user = item.user
                }
            } else {
                out.append(item)
            }
        }
        return out
    }

    /// One list of genres from several servers: the same genre spelled differently
    /// (case, accents, spacing) appears once, under the first spelling met.
    public static func mergeGenres(_ perServer: [[String]]) -> [String] {
        var keyed: [(key: String, name: String)] = []
        for name in perServer.joined() {
            let key = TextRules.normalizeName(name)
            if !key.isEmpty && !keyed.contains(where: { $0.key == key }) {
                keyed.append((key, name))
            }
        }
        // Byte order, like the desktop.
        keyed.sort { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        return keyed.map(\.name)
    }

    /// Orders titles from several servers together, as each server ordered its own.
    public static func sortByTitle(_ items: inout [MediaItem], order: FlickCore.SortOrder) {
        let keyed = items.map { (TextRules.normalizeName($0.sortTitle ?? $0.title), $0) }
        // Offsets break ties so the sort is stable.
        let sorted = keyed.enumerated().sorted { a, b in
            if a.element.0 != b.element.0 { return a.element.0.utf8.lexicographicallyPrecedes(b.element.0.utf8) }
            return a.offset < b.offset
        }
        items = sorted.map(\.element.1)
        if order == .descending { items.reverse() }
    }

    /// The `count` most recently watched titles (movies and series; an episode
    /// counts for its series), newest first, each title once.
    public static func recentSeeds(_ watched: [MediaItem], count: Int) -> [Seed] {
        var dated: [(at: Date, seed: Seed)] = []
        for m in watched {
            guard let at = m.user.lastPlayed else { continue }
            let seed: Seed
            if let e = m.episode {
                guard let series = e.series, let title = e.seriesTitle else { continue }
                seed = Seed(id: series, title: title)
            } else if m.kind == .movie || m.kind == .series {
                seed = Seed(id: m.id, title: m.title)
            } else {
                continue
            }
            dated.append((at, seed))
        }
        // Newest first; ties keep their order.
        let ordered = dated.enumerated().sorted { a, b in
            a.element.at != b.element.at ? a.element.at > b.element.at : a.offset < b.offset
        }.map(\.element.seed)
        var seeds: [Seed] = []
        for seed in ordered {
            let key = TextRules.normalizeName(seed.title)
            if !seeds.contains(where: { $0.id == seed.id || TextRules.normalizeName($0.title) == key }) {
                seeds.append(seed)
            }
            if seeds.count == count { break }
        }
        return seeds
    }

    /// Rows of "Because you watched …" from what each seed's server found similar.
    /// Watched titles and the seed itself are dropped, a title shows in one row
    /// only, and a row too thin to be worth showing is left out.
    public static func recommendationRows(_ found: [(Seed, [MediaItem])], perRow: Int) -> [HomeRow] {
        let minRow = 3
        var shown: [MediaItem] = []
        var rows: [HomeRow] = []
        for (seed, similar) in found {
            let seedKey = TextRules.normalizeName(seed.title)
            var items: [MediaItem] = []
            for item in similar {
                let itemKey = TextRules.normalizeName(item.title)
                func same(_ o: MediaItem) -> Bool {
                    o.id == item.id || (o.kind == item.kind && TextRules.normalizeName(o.title) == itemKey)
                }
                if item.user.played || item.id == seed.id || itemKey == seedKey || shown.contains(where: same) || items.contains(where: same) {
                    continue
                }
                items.append(item)
                if items.count == perRow { break }
            }
            if items.count >= minRow {
                shown.append(contentsOf: items)
                rows.append(HomeRow(kind: .recommended, title: "Because you watched \(seed.title)", items: items))
            }
        }
        return rows
    }

    /// Merges per-server home rows.
    ///
    /// * Continue Watching / Next Up: one row, ordered by last activity.
    /// * Recently Added: kept per library; with several servers the title gets
    ///   the server name so users know where it comes from.
    /// * Provider-specific rows are kept as-is.
    public static func mergeRows(_ perServer: [(String, [HomeRow])], multi: Bool) -> [HomeRow] {
        var continueWatching: [MediaItem] = []
        var nextUp: [MediaItem] = []
        var others: [HomeRow] = []
        for (server, rows) in perServer {
            for var row in rows {
                switch row.kind {
                case .continueWatching: continueWatching.append(contentsOf: row.items)
                case .nextUp: nextUp.append(contentsOf: row.items)
                default:
                    if multi { row.title = "\(row.title) from \(server)" }
                    others.append(row)
                }
            }
        }
        func byRecency(_ items: [MediaItem]) -> [MediaItem] {
            items.enumerated().sorted { a, b in
                let (x, y) = (a.element.user.lastPlayed, b.element.user.lastPlayed)
                if x != y { return isLater(x, than: y) }
                return a.offset < b.offset
            }.map(\.element)
        }
        var rows: [HomeRow] = []
        if !continueWatching.isEmpty {
            rows.append(HomeRow(kind: .continueWatching, title: "Continue Watching", items: dedupe(byRecency(continueWatching))))
        }
        if !nextUp.isEmpty {
            rows.append(HomeRow(kind: .nextUp, title: "Next Up", items: dedupe(byRecency(nextUp))))
        }
        rows.append(contentsOf: others)
        return rows
    }
}
