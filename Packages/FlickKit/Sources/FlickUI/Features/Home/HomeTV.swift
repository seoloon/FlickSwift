import SwiftUI
import FlickCore

/// Pure sizes of the tvOS Home, compiled everywhere so `swift test` covers them.
enum HomeTVLayout {
    /// The hero fills the screen but for `peek`: the first shelf's title shows.
    static func heroHeight(screen: CGFloat, peek: CGFloat) -> CGFloat { screen - peek }

    /// Continue Watching cards are a quarter larger than the other thumbs.
    static func resumeThumbWidth(_ metrics: Metrics) -> CGFloat { CGFloat(metrics.thumbWidth * 1.25) }
}

#if os(tvOS)
/// tvOS Home: opens on a full-screen hero, then the shelves.
struct HomeTV: View {
    var model: HomeModel
    var showIssues: Bool

    @Environment(\.metrics) private var metrics

    var body: some View {
        GeometryReader { geo in
            ScreenScroll {
                VStack(alignment: .leading, spacing: 0) {
                    if model.featured.isEmpty {
                        Color.clear.frame(height: metrics.pageTop)
                    } else {
                        Featured(items: model.featured,
                                 height: HomeTVLayout.heroHeight(screen: geo.size.height, peek: 96.ui))
                    }
                    if !model.issues.isEmpty, showIssues {
                        Notice(tone: .warn) { Text(model.issues.map { "\($0.name): \($0.error)" }.joined(separator: " · ")) }
                            .padding(.horizontal, metrics.gutter)
                            .padding(.bottom, 16)
                    }
                    if model.rows.isEmpty && model.recommendations.isEmpty {
                        EmptyState(L("Nothing here yet"),
                                   message: { Text(L("Your servers have nothing to show on Home. Add something to a library and it appears here.")) })
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        let all = model.rows + model.recommendations
                        ForEach(Array(all.enumerated()), id: \.offset) { i, row in
                            Shelf(title: row.title, items: row.items, shape: HomeView.shape(of: row), index: i,
                                  thumbWidth: HomeModel.isResume(row) ? HomeTVLayout.resumeThumbWidth(metrics) : nil)
                        }
                    }
                }
                .padding(.bottom, 96)
            }
            .contentBleedsUnderTop(!model.featured.isEmpty)
        }
        .ignoresSafeArea(edges: .top)
    }
}
#endif
