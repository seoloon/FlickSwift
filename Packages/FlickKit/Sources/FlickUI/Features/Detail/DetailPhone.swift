#if os(iOS)
import SwiftUI
import FlickCore

/// iPhone in portrait: a title's page as one column. The artwork (16:9)
/// across the top, under the status bar; the title and its facts; Play /
/// Resume across the width, the round actions under it (`DetailActions`);
/// the overview cut at four lines, a touch opens it. Then the seasons and
/// their episodes as a list (`EpisodeRowsPhone`), children, cast, similar
/// titles and Media Info, as `DetailView` has them. Pull to refresh comes
/// from `DetailView`.
struct DetailPhone: View {
    var model: DetailModel
    @Environment(\.metrics) private var metrics

    var body: some View {
        if let item = model.item {
            ScreenScroll {
                VStack(alignment: .leading, spacing: 0) {
                    artwork(item)
                    VStack(alignment: .leading, spacing: 20) {
                        DetailHeading(item: item, model: model)
                        if let notice = model.notice { Notice(tone: .error) { Text(notice) } }
                        DetailActions(item: item, model: model, phone: true)
                        if let overview = item.overview, !overview.isEmpty {
                            ClampedText(overview, lines: 4)
                                .font(.flick(size: 17)).lineSpacing(5)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(.horizontal, metrics.gutter)
                    .padding(.bottom, 32)
                    VStack(alignment: .leading, spacing: 16) {
                        if item.kind == .series { EpisodeList(model: model, rows: true) }
                        if item.kind == .season { seasonEpisodes(model) }
                        if item.kind == .collection || item.kind == .playlist { DetailView.childrenShelf(item, model: model) }
                        if !item.credits.isEmpty { CastRow(credits: Array(item.credits.prefix(30)), from: item.id) }
                        if !model.similar.isEmpty { Shelf(title: L("More Like This"), items: model.similar, shape: .poster, index: 2) }
                        if !item.sources.isEmpty { MediaInfo(sources: item.sources) }
                    }
                    .padding(.bottom, 96)
                }
            }
            .contentBleedsUnderTop()
        }
    }

    /// A season's episodes as the rows of a series page.
    @ViewBuilder private func seasonEpisodes(_ model: DetailModel) -> some View {
        if let children = model.children {
            if !children.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Episodes"))
                        .font(.flick(size: 21, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    EpisodeRowList(episodes: children)
                }
                .padding(.horizontal, metrics.gutter)
            }
        } else {
            CenteredSpinner()
        }
    }

    /// The backdrop at 16:9 across the screen, melting into the page at its bottom.
    private func artwork(_ item: MediaItem) -> some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { ArtworkImage(item.images.backdrop ?? item.images.thumb, size: .hero) }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .padding(.bottom, 8)
            .accessibilityHidden(true)
    }
}
#endif
