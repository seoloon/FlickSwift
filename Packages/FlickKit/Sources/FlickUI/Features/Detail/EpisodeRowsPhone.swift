#if os(iOS)
import SwiftUI
import FlickCore

/// iPhone in portrait: the open season's episodes as a vertical list, each a
/// row with its 16:9 still on the left, then "S1 E3", the title, the runtime
/// and how far it was watched. A touch opens the episode's page; a long press
/// its menu (`ItemMenu`). The season picker above stays `EpisodeList`'s.
struct EpisodeRowsPhone: View {
    var model: DetailModel
    @Environment(\.metrics) private var metrics

    var body: some View {
        let episodes = model.currentSeason.flatMap { model.episodes(season: $0) } ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text(EpisodeList.title(model))
                .font(.flick(size: 21, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            EpisodeRowList(episodes: episodes)
        }
        .padding(.horizontal, metrics.gutter)
    }
}

/// The rows for any list of episodes (a season's page uses it for its children).
struct EpisodeRowList: View {
    var episodes: [MediaItem]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(episodes, id: \.id) { EpisodeRow(item: $0) }
        }
    }
}

private struct EpisodeRow: View {
    var item: MediaItem
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(Router.self) private var router: Router?

    var body: some View {
        // As the person last left it: a toggle from the menu shows at once.
        let shown = app?.overridden(item) ?? item
        let label = Format.episodeLabel(shown)
        let runtime = Format.runtime(ms: shown.runtimeMs)
        Button { router?.go(.item(shown.id, section: router?.section ?? "")) } label: {
            HStack(spacing: 12) {
                still(shown)
                VStack(alignment: .leading, spacing: 2) {
                    if !label.isEmpty { Text(label).font(.flick(size: 13, weight: .semibold)).foregroundStyle(Theme.mutedForeground) }
                    Text(shown.title).font(.flick(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    if !runtime.isEmpty { Text(runtime).font(.flick(size: 13)).foregroundStyle(Theme.mutedForeground) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if shown.user.played {
                    Image(systemName: "checkmark").font(.flick(size: 13, weight: .heavy)).foregroundStyle(Theme.mutedForeground)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.98))
        .contextMenu { ItemMenu(item: shown) }
        .accessibilityLabel([label, shown.title, runtime].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(shown.user.played ? L("Watched") : "")
    }

    /// The still, 128 pt wide, with the progress along its bottom.
    private func still(_ item: MediaItem) -> some View {
        let progress = Format.progress(item)
        return Color.white.opacity(0.06)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(width: 128.ui)
            .overlay { ArtworkImage(item.images.thumb ?? item.images.backdrop ?? item.images.poster, size: .card) }
            .overlay(alignment: .bottom) {
                if progress > 0 {
                    Capsule().fill(.white.opacity(0.25))
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in Capsule().fill(.white).frame(width: geo.size.width * progress) }
                        }
                        .frame(height: 3.ui)
                        .padding(6.ui)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8.ui, style: .continuous))
    }
}
#endif
