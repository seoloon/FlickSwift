#if DEBUG
import SwiftUI
import FlickCore

/// Sample Search and genre pages for debug builds started with `-FlickDemo`.
enum SearchDemo {
    static let movieGenres = ["Action", "Adventure", "Animation", "Comedy", "Crime", "Drama", "Fantasy", "Horror", "Mystery", "Science Fiction", "Thriller", "War"]
    static let seriesGenres = ["Action & Adventure", "Comedy", "Crime", "Documentary", "Drama", "Mystery", "Sci-Fi & Fantasy"]
    static let movies = (0..<10).map { HomeDemo.movie($0) }

    @MainActor static func model(term: String = "", results: Bool = false) -> SearchModel {
        let covers = Dictionary(uniqueKeysWithValues: (movieGenres.enumerated().map { ("movie|\($0.element)", $0.offset) }
            + seriesGenres.enumerated().map { ("series|\($0.element)", $0.offset + 3) }).map { ($0.0, HomeDemo.images($0.1).poster!) })
        return SearchModel(genres: movieGenres, series: seriesGenres, recommendations: HomeDemo.recommendations, term: term,
                           results: results ? (0..<10).map { HomeDemo.movie($0) } : nil, covers: covers)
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
                              model: GenreGridModel(kind: kind, genre: genre, items: (0..<24).map { HomeDemo.movie($0) }, hasMore: true))
            } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: (0..<24).map { HomeDemo.movie($0) })
            ready = true
        }
    }
}
#endif
