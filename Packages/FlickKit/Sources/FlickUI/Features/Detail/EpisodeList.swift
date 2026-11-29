import SwiftUI
import FlickCore

/// A series' seasons and the episodes of the open one. Port of `Seasons` in
/// `Detail.tsx`: a season picker when there are several, then the episodes
/// as a shelf of 16:9 cards (with their progress). A card opens the
/// episode's page; its menu plays, resumes or starts it over (`ItemMenu`),
/// as on the desktop.
struct EpisodeList: View {
    var model: DetailModel
    /// iPhone in portrait (`DetailPhone`): the episodes as a vertical list (`EpisodeRowsPhone`).
    var rows = false
    @Environment(\.metrics) private var metrics

    private var season: Binding<ItemRef> {
        Binding(get: { model.currentSeason ?? model.id }, set: { model.selectedSeason = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.seasons.count > 1 {
                #if os(tvOS)
                SeasonTabsTV(seasons: model.seasons.map { Choice($0.id, $0.title) }, selection: season)
                    .padding(.bottom, 8)
                #else
                ViewThatFits(in: .horizontal) {
                    picker
                    ScrollView(.horizontal) { picker }.scrollIndicators(.hidden).scrollClipDisabled()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, metrics.gutter)
                // The whole width: up from any episode reaches the picker.
                .tvFocusSection()
                .padding(.bottom, 8)
                #endif
            }
            if let current = model.currentSeason, let episodes = model.episodes(season: current) {
                #if os(iOS)
                if rows { EpisodeRowsPhone(model: model).id(current) }
                #endif
                if !rows {
                    Shelf(title: Self.title(model), items: episodes, shape: .thumb)
                        .id(current)
                        #if os(tvOS)
                        .environment(\.episodeCaptions, true)
                        #endif
                }
                #if os(tvOS)
                EpisodeSummaryTV(episodes: episodes)
                #endif
            } else if let current = model.currentSeason, model.episodesFailed(season: current) {
                Notice(tone: .warn) {
                    HStack(spacing: 12) {
                        Text(L("The episodes could not be loaded.")).frame(maxWidth: .infinity, alignment: .leading)
                        FlickButton(L("Try again"), icon: "arrow.clockwise", size: .sm) { Task { await model.loadEpisodes(force: true) } }
                    }
                }
                .padding(.horizontal, metrics.gutter)
            } else if model.seasons.isEmpty && model.item != nil && model.childrenLoaded {
                Text(L("No episodes yet.")).foregroundStyle(Theme.mutedForeground).padding(.horizontal, metrics.gutter)
            } else {
                CenteredSpinner().padding(.horizontal, metrics.gutter)
            }
        }
        .task(id: model.currentSeason) { await model.loadEpisodes() }
    }

    /// The episodes' heading: the season's name when there is only one.
    static func title(_ model: DetailModel) -> String {
        model.seasons.count == 1 ? (model.seasons.first?.title ?? L("Episodes")) : L("Episodes")
    }

    private var picker: some View {
        Segmented(model.seasons.map { Choice($0.id, $0.title) }, selection: season, label: L("Seasons"))
    }
}
