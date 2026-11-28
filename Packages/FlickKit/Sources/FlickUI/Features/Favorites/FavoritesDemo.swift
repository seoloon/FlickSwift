#if DEBUG
import SwiftUI
import FlickCore

/// Sample Favourites for debug builds started with `-FlickDemo`
/// (`-FlickDemoFavoritesEmpty` for the empty state).
enum FavoritesDemo {
    static var items: [MediaItem] {
        // `-FlickShowcase`: the catalogue's favourite films and series.
        if let showcase = ShowcaseCatalog.current { return showcase.items.filter { $0.user.favorite && ($0.kind == .movie || $0.kind == .series) } }
        let movies = (0..<8).map { i -> MediaItem in var m = HomeDemo.movie(i); m.user.favorite = true; return m }
        let shows = (4..<9).map { i -> MediaItem in
            var s = HomeDemo.movie(i); s.kind = .series; s.id = HomeDemo.ref(200 + i); s.images = HomeDemo.images(i); s.user.favorite = true; return s
        }
        return movies + shows
    }
}

/// `FavoritesView` over the sample, shown once its artwork is in the cache.
struct FavoritesDemoScreen: View {
    var empty = false
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready { FavoritesView(model: FavoritesModel(items: empty ? [] : FavoritesDemo.items)) } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: FavoritesDemo.items)
            ready = true
        }
    }
}
#endif
