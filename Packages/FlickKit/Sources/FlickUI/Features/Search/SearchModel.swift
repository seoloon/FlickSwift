import Foundation
import Observation
import FlickCore
import FlickCatalog

/// What the Search page shows. Port of the data side of `Search.tsx`: the
/// term is searched once the typing pauses (280 ms) and only from two
/// letters; before that the page offers what to watch next, then the genres.
@MainActor @Observable
final class SearchModel {
    /// The pause after the last keystroke (the desktop's 280 ms).
    nonisolated static let debounce: Duration = .milliseconds(280)
    /// Letters before anything is asked of the servers.
    nonisolated static let minLetters = 2
    /// Titles asked of each server (the desktop's `search` command).
    nonisolated static let limit = 40
    /// Titles asked per genre cover: a few, so one without a poster does not leave the tile bare.
    nonisolated static let coverCandidates = 8

    /// What is typed, as is.
    var term = "" { didSet { if term != oldValue { termChanged() } } }

    /// The searched words (trimmed) once the pause is over.
    private(set) var query = ""
    /// `nil` until the servers answer for `query`.
    private(set) var results: [MediaItem]?
    private(set) var issues: [ServerIssue] = []
    private(set) var searching = false

    private(set) var movieGenres: [String] = []
    private(set) var seriesGenres: [String] = []
    private(set) var recommendations: [HomeRow] = []

    /// Nothing worth searching is typed: the discovery sections show.
    var showsGenres: Bool { query.count < Self.minLetters }

    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var covers: [String: ImageRef?] = [:]
    @ObservationIgnored private var discovered = false
    /// Fixed content: the titles a typed term is looked up in (debug demo).
    @ObservationIgnored private var searchable: [MediaItem]?

    init(catalog: Catalog, clock: any Clock<Duration> = ContinuousClock()) {
        self.catalog = catalog
        self.clock = clock
    }

    /// Fixed content (debug demo, previews): nothing is asked of any server;
    /// a typed term finds the `searchable` titles that contain it.
    init(genres movies: [String], series: [String], recommendations: [HomeRow] = [], term: String = "", results: [MediaItem]? = nil,
         covers: [String: ImageRef] = [:], searchable: [MediaItem]? = nil) {
        self.searchable = searchable
        self.covers = Dictionary(uniqueKeysWithValues: covers.map { ($0.key, .some($0.value)) })
        self.catalog = nil
        self.clock = ContinuousClock()
        self.movieGenres = movies
        self.seriesGenres = series
        self.recommendations = recommendations
        self.discovered = true
        self.term = term
        self.query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        self.results = results
    }

    // MARK: Typing

    private func termChanged() {
        // A new keystroke ends the wait before it; a search already on its
        // way goes on unless the words themselves change.
        debounceTask?.cancel()
        let clock = clock
        debounceTask = Task { [weak self] in
            do { try await clock.sleep(for: Self.debounce) } catch { return }
            self?.settle()
        }
    }

    private func settle() {
        let words = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words != query else { return }
        query = words
        searchTask?.cancel()
        results = nil
        issues = []
        guard words.count >= Self.minLetters, let catalog else {
            searching = false
            if words.count >= Self.minLetters, let searchable { results = searchable.filter { $0.title.localizedCaseInsensitiveContains(words) } }
            return
        }
        searching = true
        searchTask = Task { [weak self] in
            let answer = await catalog.search(words, limit: Self.limit)
            guard let self, !Task.isCancelled, self.query == words else { return }
            self.results = answer.data
            self.issues = answer.issues
            self.searching = false
        }
    }

    /// Waits for the pending pause and search, if any (tests).
    func idle() async {
        await debounceTask?.value
        await searchTask?.value
    }

    // MARK: Discovery

    /// What to watch next, then the genres: asked on first show, and again
    /// on the next one while a server failed to answer.
    func loadDiscover() async {
        guard let catalog, !discovered else { return }
        discovered = true
        async let movies = catalog.genres(.movie)
        async let series = catalog.genres(.series)
        let (m, s) = await (movies, series)
        movieGenres = m.data
        seriesGenres = s.data
        let rows = await catalog.recommendations()
        // Nothing watched yet means no rows: the section is simply absent.
        recommendations = rows.data
        if !(m.issues.isEmpty && s.issues.isEmpty && rows.issues.isEmpty) { discovered = false }
    }

    /// A poster of a random title of the genre, drawn once per session
    /// (never again on a later render) or `nil` when none has one.
    func cover(_ kind: ItemKind, _ genre: String) async -> ImageRef? {
        let key = "\(kind.rawValue)|\(genre)"
        if let known = covers[key] { return known }
        guard let catalog else { return nil }
        let page = await catalog.byGenre(GenreQuery(kind: kind, genre: genre, sort: .random, order: .ascending, start: 0, limit: Self.coverCandidates))
        let drawn = page.data.compactMap(\.images.poster).randomElement()
        // A failed read is not remembered: the tile asks again next time.
        if page.issues.isEmpty || drawn != nil { covers[key] = .some(drawn) }
        return drawn
    }
}
