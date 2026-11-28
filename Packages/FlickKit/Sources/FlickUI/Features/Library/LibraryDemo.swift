#if DEBUG
import SwiftUI
import FlickCore
import FlickCatalog

/// Sample libraries and titles for debug builds started with `-FlickDemo`.
enum LibraryDemo {
    private static let other = ServerDescriptor.preview(name: "Living room", kind: .plex)
    private static let home = ServerDescriptor.preview(name: "Seoflix", kind: .jellyfin)

    private static func library(_ key: String, _ name: String, _ kind: LibraryKind, _ count: Int?, in server: ServerDescriptor) -> Library {
        Library(id: ItemRef(server: HomeDemo.server, key: key), name: name, kind: kind, itemCount: count)
    }

    /// `-FlickShowcase`: the catalogue's server, with its films and series.
    static let libraries: [ServerLibraries] = ShowcaseCatalog.current?.libraries ?? [
        ServerLibraries(server: home, libraries: [
            library("lib-movies", "Movies", .movies, 120, in: home),
            library("lib-shows", "TV Shows", .shows, 48, in: home),
            library("lib-music", "Music", .music, nil, in: home),
        ]),
        ServerLibraries(server: other, libraries: [
            library("lib-4k", "4K Movies", .movies, 36, in: other),
            library("lib-anime", "Anime", .shows, 22, in: other),
        ]),
    ]

    static func items(for library: Library) -> [MediaItem] {
        if let showcase = ShowcaseCatalog.current { return showcase.items(in: library) }
        return (0..<40).map { HomeDemo.movie($0, played: $0 % 5 == 0) }
    }
}

/// `LibrariesView` over the sample.
struct LibraryDemoScreen: View {
    var kind: LibraryKind?

    var body: some View {
        LibrariesView(kind: kind, demo: Aggregated(data: LibraryDemo.libraries, issues: []))
    }
}

/// A grid over the sample, shown once its artwork is in the cache.
struct LibraryDemoGrid: View {
    var library: Library
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                LibraryGridView(model: LibraryGridModel(library: library.id, items: LibraryDemo.items(for: library)), name: library.name)
            } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: LibraryDemo.items(for: library))
            ready = true
        }
    }
}
#endif
