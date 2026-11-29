#if os(tvOS)
import SwiftUI
import FlickCore

/// tvOS: a title's page on its artwork, which stays still while the page
/// scrolls over it and darkens (the TV app). The title block sits at the
/// bottom left: heading, actions, then the overview, which takes the remote's
/// focus and opens the whole text. Below: seasons and episodes, children,
/// cast, similar titles and Media Info, as `DetailView` has them.
struct DetailTV: View {
    var model: DetailModel
    @Environment(\.metrics) private var metrics
    /// 0 at rest, 1 once the title block has scrolled away: the veil over the artwork follows it.
    @State private var scrolled: CGFloat = 0
    @State private var readingOverview = false

    var body: some View {
        if let item = model.item {
            ScreenScroll {
                VStack(alignment: .leading, spacing: 0) {
                    heading(item)
                    VStack(alignment: .leading, spacing: 16.ui) {
                        if item.kind == .series { EpisodeList(model: model) }
                        if item.kind == .season || item.kind == .collection || item.kind == .playlist { DetailView.childrenShelf(item, model: model) }
                        if !item.credits.isEmpty { CastRow(credits: Array(item.credits.prefix(30)), from: item.id) }
                        if !model.similar.isEmpty { Shelf(title: L("More Like This"), items: model.similar, shape: .poster, index: 2) }
                        if !item.sources.isEmpty { MediaInfo(sources: item.sources) }
                    }
                    .padding(.bottom, 96.ui)
                }
            }
            .contentBleedsUnderTop()
            // Outside the scroller: the artwork does not move.
            .background {
                ZStack {
                    HeroBackdrop(image: item.images.backdrop ?? item.images.thumb)
                    Color.black.opacity(0.85 * scrolled)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func heading(_ item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            // The screen but for the next row's title, as on Home.
            Color.clear
                .containerRelativeFrame(.vertical) { screen, _ in HomeTVLayout.heroHeight(screen: screen, peek: 96.ui) }
                .frame(maxWidth: .infinity)
                // Back at the top of the page, scrolled away with it (floating, it covered the title).
                .overlay(alignment: .topLeading) {
                    BackButton()
                        .padding(.top, metrics.pageTop)
                        .padding(.leading, metrics.gutter)
                }
            VStack(alignment: .leading, spacing: 20.ui) {
                DetailHeading(item: item, model: model)
                if let notice = model.notice { Notice(tone: .error) { Text(notice) } }
                DetailActions(item: item, model: model)
                    .tvFocusSection()
                if let overview = item.overview, !overview.isEmpty { overviewLine(overview, title: item.title) }
            }
            .frame(maxWidth: 768.ui, alignment: .leading)
            .padding(.horizontal, metrics.gutter)
            .padding(.bottom, 56.ui)
        }
        // The whole width: up from any card below, or down from any tab, reaches the block.
        .tvFocusSection()
        .onGeometryChange(for: CGFloat.self) { geo in
            let frame = geo.frame(in: .scrollView)
            return min(max(-frame.minY / max(frame.height, 1), 0), 1)
        } action: { scrolled = $0 }
    }

    /// Three lines the remote lands on; Select opens the whole text, a line per paragraph.
    /// A `Button`, not a focusable line with a tap: the dialog's `.disabled`
    /// cover only takes the focus off controls, so the line kept it and Back
    /// went past the dialog to the system, leaving the app.
    private func overviewLine(_ overview: String, title: String) -> some View {
        Button { readingOverview = true } label: {
            FlickInteractive { focused in
                Text(overview)
                    .font(.flick(size: 17)).lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 672.ui, alignment: .leading)
                    // As `readableLine()` draws it.
                    .padding(.horizontal, 8.ui)
                    .padding(.vertical, 4.ui)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(focused ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8.ui, style: .continuous))
                    .flickAnimation(.easeOut(duration: 0.15), value: focused)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.98))
        // Back on it once the dialog closes.
        .remembersRemoteFocus()
        .flickDialog(isPresented: $readingOverview, title: title) {
                // As high as the text while it fits; else a fixed height the remote scrolls line by line.
                ViewThatFits(in: .vertical) {
                    paragraphs(overview)
                    ScrollView { paragraphs(overview) }.frame(height: 640.ui)
                }
            }
    }

    private func paragraphs(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 12.ui) {
            ForEach(Array(overview.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { index, paragraph in
                Text(String(paragraph))
                    .font(.flick(size: 17)).lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.85))
                    .readableLine()
                    // Nothing else in the dialog claims the remote: without this the focus
                    // stays on the overview under it, and Back reaches the system.
                    .takesRemoteFocusOnAppear(index == 0)
            }
        }
    }
}
#endif
