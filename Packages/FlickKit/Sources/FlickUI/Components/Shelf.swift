import SwiftUI
import FlickCore

/// Horizontal shelf of cards. Cards snap to the gutter; the track pads
/// vertically so a lifted card and its shadow are never clipped, and its
/// edges fade only where more cards lie beyond them.
struct Shelf<Action: View>: View {
    var title: String
    var items: [MediaItem]
    var shape: MediaCard.Shape
    /// Position on the screen: the entrance is staggered by it.
    var index: Int
    /// Thumb card width; `nil` = `metrics.thumbWidth` (tvOS Home enlarges Continue Watching).
    var thumbWidth: CGFloat?
    var action: Action

    @Environment(\.metrics) private var metrics
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The page's: the shelf itself comes into view there.
    @Environment(\.scrollTarget) private var pageTarget
    @State private var shown = false
    @State private var rowID: AnyHashable = UUID()

    init(title: String, items: [MediaItem], shape: MediaCard.Shape, index: Int = 0, thumbWidth: CGFloat? = nil,
         @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.title = title
        self.items = items
        self.shape = shape
        self.index = index
        self.thumbWidth = thumbWidth
        self.action = action()
    }

    private var cardMetrics: Metrics {
        var m = metrics
        if let thumbWidth { m.thumbWidth = Double(thumbWidth) }
        return m
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(title)
                    .font(.flick(size: 21, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                action
            }
            .padding(.horizontal, metrics.gutter)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: metrics.cardGap) {
                        ForEach(items, id: \.id) { item in
                            MediaCard(item: item, shape: shape)
                                .environment(\.metrics, cardMetrics)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.top, 24.ui)
                    .padding(.bottom, 40.ui)
                    // The focused card along the shelf, then the shelf down the page.
                    .environment(\.scrollTarget, ScrollTarget { id in
                        withAnimation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion)) { proxy.scrollTo(id) }
                        pageTarget?(rowID)
                    })
                }
                .contentMargins(.horizontal, metrics.gutter, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .scrollEdgeFade(.horizontal, size: metrics.gutter)
                // Down from a card far along the shelf above still lands on this one.
                .tvFocusSection()
                .padding(.top, -8)
            }
        }
        .id(rowID)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 24)
        .task {
            let animation = Motion.reduced(Motion.enter.delay(Double(min(index, 6)) * 0.05),
                                           intensity: intensity, reduceMotion: reduceMotion)
            withAnimation(animation) { shown = true }
        }
    }
}

/// Soft edges on a scrolling zone (port of `useScrollFade` + `scroll-fade-x/y`):
/// content melts away where more of it lies beyond the edge, and only
/// there. The fade length animates when an edge appears or goes.
private struct ScrollEdgeFade: ViewModifier {
    var axis: Axis
    var size: CGFloat
    @State private var edges = Edges()

    struct Edges: Equatable {
        var start = false
        var end = false
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edges.self) { geo in
                let offset = axis == .horizontal ? geo.contentOffset.x : geo.contentOffset.y
                let leading = axis == .horizontal ? geo.contentInsets.leading : geo.contentInsets.top
                let trailing = axis == .horizontal ? geo.contentInsets.trailing : geo.contentInsets.bottom
                let visible = axis == .horizontal ? geo.containerSize.width : geo.containerSize.height
                let total = axis == .horizontal ? geo.contentSize.width : geo.contentSize.height
                return Edges(start: offset + leading > 2, end: offset + visible < total + trailing - 2)
            } action: { _, new in
                edges = new
            }
            .mask {
                let stack = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                stack {
                    LinearGradient(colors: [.clear, .black], startPoint: axis == .horizontal ? .leading : .top,
                                   endPoint: axis == .horizontal ? .trailing : .bottom)
                        .frame(width: axis == .horizontal ? (edges.start ? size : 0) : nil,
                               height: axis == .vertical ? (edges.start ? size : 0) : nil)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: axis == .horizontal ? .leading : .top,
                                   endPoint: axis == .horizontal ? .trailing : .bottom)
                        .frame(width: axis == .horizontal ? (edges.end ? size : 0) : nil,
                               height: axis == .vertical ? (edges.end ? size : 0) : nil)
                }
                .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.35), value: edges)
            }
    }
}

extension View {
    /// Fades the scroller's edges where its content continues.
    func scrollEdgeFade(_ axis: Axis, size: CGFloat) -> some View {
        modifier(ScrollEdgeFade(axis: axis, size: size))
    }
}

#Preview {
    let server = ServerID()
    let items = (1...12).map { MediaItem(id: ItemRef(server: server, key: "\($0)"), kind: .movie, title: "Title \($0)", year: 2000 + $0) }
    VStack(alignment: .leading, spacing: 8) {
        Shelf(title: "Recently Added", items: items, shape: .poster)
        Shelf(title: "Continue Watching", items: items, shape: .thumb, index: 1)
    }
    .frame(width: 1100)
    .background(Theme.background)
}
