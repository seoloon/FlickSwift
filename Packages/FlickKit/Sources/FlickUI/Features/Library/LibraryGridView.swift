import SwiftUI
import FlickCore
import FlickCatalog

/// One library's titles in a grid, loaded a page at a time as it scrolls.
/// Port of `LibraryGrid.tsx`: back button, title and count, sort and filter
/// controls on the right, posters below.
struct LibraryGridView: View {
    var name: String
    @State private var model: LibraryGridModel
    @Environment(\.metrics) private var metrics

    init(model: LibraryGridModel, name: String) {
        _model = State(initialValue: model)
        self.name = name
    }

    private struct Request: Hashable {
        var sort: SortBy
        var filter: LibraryFilter
    }

    /// How many titles before the end the next page is asked for.
    private static let prefetch = 24

    var body: some View {
        #if DEBUG
        ScrollViewReader { proxy in
            screen.task {
                guard ProcessInfo.processInfo.arguments.contains("-FlickDemoScrolled") else { return }
                try? await Task.sleep(for: .seconds(3))
                if model.items.count > 14 { proxy.scrollTo(model.items[14].id, anchor: .top) }
            }
        }
        #else
        screen
        #endif
    }

    private var screen: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 32) {
                BackButton()
                PageHeader(name, lead: model.total.map { L("\($0) titles") })
                controls
                if let error = model.error {
                    Notice(tone: .error) {
                        HStack(spacing: 12) {
                            Text(error).frame(maxWidth: .infinity, alignment: .leading)
                            FlickButton(L("Try again"), icon: "arrow.clockwise", size: .sm) { Task { await model.retry() } }
                        }
                    }
                }
                if model.total == nil && model.error == nil {
                    CenteredSpinner()
                } else if model.total == 0 {
                    Text(L("Nothing in this library yet.")).foregroundStyle(Theme.mutedForeground)
                } else {
                    grid
                }
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, metrics.pageTop)
            .padding(.bottom, 96)
        }
        .task(id: Request(sort: model.sort, filter: model.filter)) { await model.loadMore() }
        #if os(iOS)
        .refreshable { await model.refresh() }
        #endif
    }

    /// Sort and filter; they scroll sideways when the screen is narrower than both.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            controlStrips.frame(maxWidth: .infinity, alignment: .leading)
            // Unclipped, as `Segmented`'s own strip: a focused pill grows past the scroller.
            ScrollView(.horizontal) { controlStrips }.scrollIndicators(.hidden).scrollClipDisabled()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The whole width: up from any card of the first row, or down from any tab, reaches them.
        .tvFocusSection()
    }

    private var controlStrips: some View {
        HStack(spacing: 12) {
            Segmented([Choice(SortBy.title, L("A–Z")), Choice(.dateAdded, L("Recently Added")),
                       Choice(.releaseDate, L("Release Date")), Choice(.rating, L("Rating"))],
                      selection: $model.sort, label: L("Sort"))
            Segmented([Choice(LibraryFilter.all, L("All")), Choice(.unplayed, L("Unwatched"))],
                      selection: $model.filter, label: L("Filter"))
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: metrics.posterWidth), spacing: metrics.cardGap, alignment: .top)],
                  alignment: .leading, spacing: metrics.cardGap) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                MediaCard(item: item, shape: .poster, fluid: true)
                    .onAppear {
                        if index >= model.items.count - Self.prefetch { Task { await model.loadMore() } }
                    }
            }
            if !model.isComplete && model.error == nil {
                ForEach(0..<6, id: \.self) { _ in CardPlaceholder(shape: .poster, fluid: true) }
                    .onAppear { Task { await model.loadMore() } }
            }
        }
    }
}
