import SwiftUI
import FlickCore
import FlickCatalog

/// The titles of one genre (movies or series, never mixed), reached from a
/// genre tile on Search. Port of `GenreGrid.tsx`: back button, genre and
/// count, posters below, "Load More" for the next page.
struct GenreGridView: View {
    var kind: ItemKind
    var genre: String
    @State private var model: GenreGridModel
    @Environment(\.metrics) private var metrics

    init(kind: ItemKind, genre: String, model: GenreGridModel) {
        self.kind = kind
        self.genre = genre
        _model = State(initialValue: model)
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 32) {
                BackButton()
                PageHeader(genre, lead: model.loaded ? L("\(model.items.count)\(model.hasMore ? "+" : "") \(model.noun)") : nil)
                if !model.issues.isEmpty {
                    Notice(tone: .warn) { Text(L("Some servers did not answer: \(model.issues.map(\.name).joined(separator: ", "))")) }
                }
                if !model.loaded {
                    CenteredSpinner()
                } else if model.items.isEmpty {
                    Text(L("No \(model.noun) in \(genre) on your servers.")).font(.system(size: 18)).foregroundStyle(Theme.mutedForeground)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: metrics.posterWidth), spacing: metrics.cardGap, alignment: .top)],
                              alignment: .leading, spacing: metrics.cardGap) {
                        ForEach(model.items, id: \.id) { MediaCard(item: $0, shape: .poster, fluid: true) }
                    }
                    if model.hasMore {
                        FlickButton(model.loading ? L("Loading…") : L("Load More"), size: .sm) { Task { await model.loadMore() } }
                            .disabled(model.loading)
                    }
                }
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, metrics.pageTop)
            .padding(.bottom, 96)
        }
        .task { await model.loadMore() }
    }
}
