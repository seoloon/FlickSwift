import SwiftUI

/// A screen's vertical scroller. Its edges cannot be masked (that would cut
/// the glass panels inside off from the ambient artwork), so a light veil
/// sits at the top once scrolled and at the bottom while content remains;
/// the system's soft scroll edge adds its blur where it applies. It tells
/// Flick Frame when it is scrolled (`PageScrolledKey`) and goes back to its
/// top when asked (`scrollToTop`).
struct ScreenScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.metrics) private var metrics
    @Environment(\.scrollToTop) private var scrollToTop
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False on the kept pages under the top one (`RouteStack`).
    @Environment(\.isEnabled) private var isEnabled
    @State private var edges = Edges()
    @State private var position = ScrollPosition()

    private struct Edges: Equatable {
        var top = false
        var bottom = false
        /// Past 40 pt: the Flick Frame bar slides away.
        var scrolled = false
    }

    var body: some View {
        ScrollViewReader { proxy in scroller(proxy) }
    }

    private func scroller(_ proxy: ScrollViewProxy) -> some View {
        ScrollView(.vertical) {
            content.frame(maxWidth: .infinity, alignment: .leading)
                // The spatial focus's target, by the least scroll that shows it (`scrollIntoView`, "nearest").
                .environment(\.scrollTarget, ScrollTarget { id in
                    withAnimation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion)) { proxy.scrollTo(id) }
                })
        }
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        #if os(tvOS)
        // Edge to edge across a television: artwork and shelves run to the
        // screen's sides and bottom, and the pages' own `gutter` (wider than
        // the overscan's margin) keeps text and controls in. Inside the safe
        // area the whole page sat in a framed rectangle. The top stays
        // inside: page titles sit under the Flick Frame bar, which keeps it.
        .ignoresSafeArea(edges: [.horizontal, .bottom])
        #endif
        // Heroes pass under the floating sidebar: their artwork draws left of this scroller.
        .scrollClipDisabled()
        #if os(tvOS)
        // The system's edge effect fills the safe-area bands (60 pt top and
        // bottom, inside the 80 pt sides) once the scroller runs under them:
        // hard-edged frosted rectangles across the hero and the last shelf.
        // The veils below soften the edges instead.
        .scrollEdgeEffectHidden(true, for: .all)
        #else
        .scrollEdgeEffectStyle(.soft, for: .all)
        #endif
        .onScrollGeometryChange(for: Edges.self) { geo in
            let offset = geo.contentOffset.y + geo.contentInsets.top
            let visible = geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom
            return Edges(top: offset > 2, bottom: offset + visible < geo.contentSize.height - 2, scrolled: offset > 40)
        } action: { _, new in
            edges = new
        }
        .preference(key: PageScrolledKey.self, value: edges.scrolled)
        .onChange(of: scrollToTop) {
            guard isEnabled else { return }
            withAnimation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion)) { position.scrollTo(edge: .top) }
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .reachingWindowEdge(metrics.contentLeft > 0)
                .frame(height: 80)
                .opacity(edges.top ? 1 : 0)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(Self.bottomVeil.opacity)], startPoint: .top, endPoint: .bottom)
                .reachingWindowEdge(metrics.contentLeft > 0)
                .frame(height: Self.bottomVeil.height)
                .opacity(edges.bottom ? 1 : 0)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.5), value: edges)
    }

    /// A television's bottom edge slices the next shelf's cards: a deeper
    /// veil melts them into the backdrop instead.
    private static var bottomVeil: (height: CGFloat, opacity: Double) {
        #if os(tvOS)
        (180, 0.55)
        #else
        (64, 0.35)
        #endif
    }
}

extension View {
    /// Lets a screen's content run under the top safe area (artwork under the
    /// status bar, or the television's top edge). Only screens that open on
    /// a hero ask for it: their text sits at the hero's bottom, far from the
    /// overscan.
    @ViewBuilder func contentBleedsUnderTop(_ on: Bool = true) -> some View {
        ignoresSafeArea(edges: on ? .top : [])
    }
}

private extension View {
    /// Stretches a veil left to the window's edge, under the floating
    /// sidebar, like the desktop's full-width scroll edges (`fixed inset-x-0`):
    /// stopping at the scroller left a seam beside the sidebar (H2). Only in
    /// the sidebar layout (`on`): elsewhere the left is a safe area, as the right.
    @ViewBuilder func reachingWindowEdge(_ on: Bool) -> some View {
        if on {
            GeometryReader { geo in
                let lead = max(geo.frame(in: .global).minX, 0)
                self.frame(width: geo.size.width + lead).offset(x: -lead)
            }
        } else {
            self
        }
    }
}

/// Page scaffolding shared by the non-media screens.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.metrics) private var metrics

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 32) { content }
                .padding(.horizontal, metrics.gutter)
                .padding(.top, metrics.pageTop)
                .padding(.bottom, 96)
        }
    }
}

struct PageHeader<Actions: View>: View {
    var title: String
    var lead: String?
    var monospacedTitle: Bool
    var actions: Actions
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    init(_ title: String, lead: String? = nil, monospacedTitle: Bool = false, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.lead = lead
        self.monospacedTitle = monospacedTitle
        self.actions = actions()
    }

    var body: some View {
        FlowLayout(spacing: 32, lineSpacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(monospacedTitle ? .flick(size: 44, weight: .bold).monospacedDigit() : .flick(size: 44, weight: .bold))
                    .tracking(-1)
                    .accessibilityAddTraits(.isHeader)
                if let lead {
                    Text(lead).font(.flick(size: 17)).lineSpacing(5).foregroundStyle(Theme.mutedForeground)
                }
            }
            .frame(maxWidth: 768, alignment: .leading)
            .opacity(shown ? 1 : 0)
            // Glass controls slide only, as on the desktop.
            HStack(spacing: 12) { actions }
        }
        .offset(y: shown ? 0 : 12)
        .foregroundStyle(.white)
        .task { withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) { shown = true } }
    }
}

/// A frosted card grouping related content.
struct Panel<Content: View, Actions: View>: View {
    var title: String?
    var content: Content
    var actions: Actions
    @Environment(\.metrics) private var metrics

    init(_ title: String? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.actions = actions()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if title != nil || Actions.self != EmptyView.self {
                HStack(spacing: 16) {
                    if let title { Text(title).font(.flick(size: 18, weight: .semibold)) }
                    Spacer(minLength: 0)
                    actions
                }
            }
            content
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flickGlass(in: RoundedRectangle(cornerRadius: metrics.radius3XL, style: .continuous))
    }
}

/// Label / value facts, e.g. technical details.
struct Facts: View {
    var rows: [(String, String)]
    var mono = false

    var body: some View {
        #if os(tvOS)
        // Each row takes focus: the remote reaches Media Info at the page's end.
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 24.ui) {
                    Text(row.0).foregroundStyle(Theme.mutedForeground).frame(width: 192.ui, alignment: .leading)
                    Text(row.1).foregroundStyle(.white.opacity(0.9))
                }
                .readableLine()
            }
        }
        .font(mono ? .flick(size: 12, design: .monospaced) : .flick(size: 14))
        #else
        grid
        #endif
    }

    private var grid: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.0).foregroundStyle(Theme.mutedForeground).frame(minWidth: 128, alignment: .leading)
                    Text(row.1).foregroundStyle(.white.opacity(0.9))
                        #if !os(tvOS)
                        .textSelection(.enabled)
                        #endif
                }
            }
        }
        .font(mono ? .flick(size: 12, design: .monospaced) : .flick(size: 14))
    }
}

#Preview {
    Page {
        PageHeader("Settings", lead: "Servers, playback and how Flick looks.") {
            FlickButton("Add a server", icon: "plus", variant: .primary) {}
        }
        Panel("Playback info") {
            Facts(rows: [("Container", "MKV"), ("Video", "HEVC Main 10 · 4K · HDR10"), ("Audio", "E-AC3 5.1 · English")])
        }
    }
    .background(Theme.background)
}
