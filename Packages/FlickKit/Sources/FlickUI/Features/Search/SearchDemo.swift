#if DEBUG
import SwiftUI
import FlickCore

/// Sample Search and genre pages for debug builds started with `-FlickDemo`.
enum SearchDemo {
    static let movieGenres = ["Action", "Adventure", "Animation", "Comedy", "Crime", "Drama", "Fantasy", "Horror", "Mystery", "Science Fiction", "Thriller", "War"]
    static let seriesGenres = ["Action & Adventure", "Comedy", "Crime", "Documentary", "Drama", "Mystery", "Sci-Fi & Fantasy"]
    static let movies = (0..<10).map { HomeDemo.movie($0) }

    @MainActor static func model(term: String = "", results: Bool = false) -> SearchModel {
        if let showcase = ShowcaseCatalog.current { return model(showcase, term: term, results: results) }
        let covers = Dictionary(uniqueKeysWithValues: (movieGenres.enumerated().map { ("movie|\($0.element)", $0.offset) }
            + seriesGenres.enumerated().map { ("series|\($0.element)", $0.offset + 3) }).map { ($0.0, HomeDemo.images($0.1).poster!) })
        return SearchModel(genres: movieGenres, series: seriesGenres, recommendations: HomeDemo.recommendations, term: term,
                           results: results ? movies : nil, covers: covers, searchable: movies)
    }

    /// `-FlickShowcase`: the catalogue's genres (each tile on a title of its
    /// genre) and titles; the results are the titles that hold the term, as a
    /// real search would show them (screenshots).
    @MainActor private static func model(_ showcase: ShowcaseCatalog, term: String, results: Bool) -> SearchModel {
        let titles = showcase.movies + showcase.shows
        var covers: [String: ImageRef] = [:]
        for item in titles {
            for genre in item.genres where covers["\(item.kind.rawValue)|\(genre)"] == nil { covers["\(item.kind.rawValue)|\(genre)"] = item.images.poster }
        }
        func genres(_ kind: ItemKind) -> [String] { Set(titles.filter { $0.kind == kind }.flatMap(\.genres)).sorted() }
        return SearchModel(genres: genres(.movie), series: genres(.series), term: term,
                           results: results ? titles.filter { $0.title.localizedCaseInsensitiveContains(term) } : nil,
                           covers: covers, searchable: titles)
    }

    /// `-FlickDemoSearchResults [term]`: the typed term ("ar" when none follows); empty without the flag.
    static func demoTerm(_ args: [String]) -> String {
        guard let i = args.firstIndex(of: "-FlickDemoSearchResults") else { return "" }
        if i + 1 < args.count, !args[i + 1].hasPrefix("-") { return args[i + 1] }
        return "ar"
    }

    /// A genre page's titles: the sample's, or the catalogue's of that kind and genre.
    static func genreItems(_ kind: ItemKind, _ genre: String) -> [MediaItem] {
        if let showcase = ShowcaseCatalog.current { return showcase.items.filter { $0.kind == kind && $0.genres.contains(genre) } }
        return (0..<24).map { HomeDemo.movie($0) }
    }
}

/// `SearchView` over the sample, shown once its artwork is in the cache.
struct SearchDemoScreen: View {
    var term: String
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready { SearchView(model: SearchDemo.model(term: term, results: !term.isEmpty)) } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: (0..<10).map { HomeDemo.movie($0) } + HomeDemo.recommendations.flatMap(\.items))
            ready = true
        }
    }
}

/// A genre page over the sample.
struct GenreDemoScreen: View {
    var kind: ItemKind
    var genre: String
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                GenreGridView(kind: kind, genre: genre,
                              model: GenreGridModel(kind: kind, genre: genre, items: SearchDemo.genreItems(kind, genre), hasMore: ShowcaseCatalog.current == nil))
            } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: (0..<24).map { HomeDemo.movie($0) })
            ready = true
        }
    }
}
#endif
