import SwiftUI
import FlickCore
import FlickCatalog

/// Search: a field, the titles it finds, and before anything is typed what
/// to watch next and the genres to browse. Port of `Search.tsx`.
struct SearchView: View {
    @State private var model: SearchModel
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.metrics) private var metrics

    init(model: SearchModel) { _model = State(initialValue: model) }

    /// tvOS: the system's inline keyboard (`SearchTV`) instead of our field.
    /// The one-line switch back to the field: set this to false.
    static let inlineKeyboard = false

    var body: some View {
        #if os(tvOS)
        if Self.inlineKeyboard { SearchTV(term: $model.term) { page(field: false) } } else { page(field: true) }
        #else
        page(field: true)
        #endif
    }

    private func page(field showsField: Bool) -> some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 32) {
                    if showsField {
                        PageHeader(L("Search"))
                        FlickTextField(L("Titles, people, collections"), text: $model.term, kind: .search,
                                       prompt: L("Titles, people, collections"), large: true, autofocus: Self.autofocus)
                            .frame(maxWidth: 672)
                            // tvOS: the whole row, so "down" from any entry of the bar reaches the field.
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .tvFocusSection()
                    }
                    results
                }
                .padding(.horizontal, metrics.gutter)
                if model.showsGenres { discover }
            }
            // Clears the Flick Frame bar, over the system search field too (tune from the capture).
            .padding(.top, metrics.pageTop)
            .padding(.bottom, 96)
        }
        #if os(iOS)
        // The keyboard goes as soon as the results move.
        .scrollDismissesKeyboard(.immediately)
        #endif
        // Once the stored servers are connected: before that every answer is empty.
        .task(id: app.ready) {
            guard app.ready else { return }
            await model.loadDiscover()
        }
    }

    /// The desktop focuses the field on arrival. On macOS and iPad; not on
    /// iPhone, where the keyboard would cover the genres, nor on tvOS (its field, when `inlineKeyboard` is off).
    private static var autofocus: Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    @ViewBuilder private var results: some View {
        if model.searching { Spinner() }
        if let found = model.results {
            if !model.issues.isEmpty {
                Notice(tone: .warn) { Text(L("Some servers did not answer: \(model.issues.map(\.name).joined(separator: ", "))")) }
            }
            if found.isEmpty {
                Text(L("Nothing matches “\(model.query)” on your servers."))
                    .font(.flick(size: 18)).foregroundStyle(Theme.mutedForeground)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: metrics.posterWidth), spacing: metrics.cardGap, alignment: .top)],
                          alignment: .leading, spacing: metrics.cardGap) {
                    ForEach(found, id: \.id) { MediaCard(item: $0, shape: .poster, fluid: true) }
                }
            }
        }
    }

    /// Before anything is typed: what to watch next, then the genres.
    @ViewBuilder private var discover: some View {
        ForEach(Array(model.recommendations.enumerated()), id: \.element.title) { index, row in
            Shelf(title: row.title, items: row.items, shape: .poster, index: index)
        }
        genres(L("Movie Genres"), kind: .movie, names: model.movieGenres)
        genres(L("TV Show Genres"), kind: .series, names: model.seriesGenres)
    }

    @ViewBuilder private func genres(_ title: String, kind: ItemKind, names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.flick(size: 21, weight: .semibold))
                    .tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                // Room around each tile for it to grow without being clipped.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: (metrics.gutter < 40 ? 150 : 224).ui), spacing: metrics.cardGap)],
                          alignment: .leading, spacing: metrics.cardGap) {
                    ForEach(names, id: \.self) { name in
                        GenreTile(kind: kind, genre: name, cover: { await model.cover(kind, name) }) {
                            router.go(.genre(kind, name))
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .padding(.horizontal, metrics.gutter)
        }
    }
}
