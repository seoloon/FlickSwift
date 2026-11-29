import SwiftUI
import Observation
import FlickCore
import FlickCatalog

/// What the Favourites screen shows: the favourites of every server.
@MainActor @Observable
final class FavoritesModel {
    /// The desktop asks for 200 (`favorites` command).
    nonisolated static let limit = 200

    private(set) var items: [MediaItem] = []
    private(set) var issues: [ServerIssue] = []
    /// False until the first answer; a reload keeps what is shown meanwhile.
    private(set) var loaded = false

    @ObservationIgnored private let catalog: Catalog?

    init(catalog: Catalog) { self.catalog = catalog }

    /// Fixed content (debug demo): `load()` does nothing.
    init(items: [MediaItem]) {
        catalog = nil
        self.items = items
        loaded = true
    }

    func load() async {
        guard let catalog else { return }
        let found = await catalog.favorites(limit: Self.limit)
        guard !Task.isCancelled else { return }
        // Every server failed on a reload: keep what is shown, say why.
        if !(found.data.isEmpty && !found.issues.isEmpty && loaded) { items = found.data }
        issues = found.issues
        loaded = true
    }
}

/// Favourites of the profile in use: Jellyfin favourites and, for Plex, the
/// plex.tv Watchlist titles the servers have; one shelf per kind. Port of
/// `Favorites.tsx`.
struct FavoritesView: View {
    @Environment(AppModel.self) private var app
    @Environment(AmbientState.self) private var ambient
    @Environment(\.metrics) private var metrics
    @State private var model: FavoritesModel

    init(model: FavoritesModel) { _model = State(initialValue: model) }

    var body: some View {
        let items = visibleFavorites(model.items, overridden: app.overridden)
        Group {
            if !model.loaded {
                ScreenScroll { CenteredSpinner() }
            } else if items.isEmpty {
                ScreenScroll {
                    EmptyState(L("No favourites yet"),
                               icon: { Image(systemName: "heart").font(.flick(size: 56)).foregroundStyle(.white.opacity(0.7)) },
                               message: { Text(L("Add titles with the heart on their page. On Plex, favourites are your plex.tv Watchlist, shared with the Plex apps.")) })
                        .padding(.top, metrics.pageTop)
                }
            } else {
                content(items)
            }
        }
        // Reloads after a toggle (`homeGeneration`, also bumped by a profile
        // switch) and when the servers change.
        .task(id: app.homeKey) {
            guard app.ready else { return }
            await model.load()
        }
        #if os(iOS)
        .refreshable { await model.load() }
        #endif
        // The first title gives the ambience.
        .onChange(of: items.first?.id, initial: true) { _, _ in
            if let first = items.first { ambient.show(first) }
        }
    }

    private func content(_ items: [MediaItem]) -> some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 16) {
                    PageHeader(L("Favourites"))
                    if !model.issues.isEmpty {
                        Notice(tone: .warn) { Text(L("Some servers did not answer: \(model.issues.map(\.name).joined(separator: ", "))")) }
                    }
                }
                .padding(.horizontal, metrics.gutter)
                .padding(.top, metrics.pageTop)
                ForEach(Array(favoriteShelves(items).enumerated()), id: \.element.title) { index, shelf in
                    Shelf(title: shelf.title, items: shelf.items, shape: shelf.shape, index: index)
                }
            }
            .padding(.bottom, 96)
        }
    }
}
