import SwiftUI
import Observation
import FlickCore

/// The carousel's clock: 9 s per slide, held while the slide is looked at.
/// Kept apart from the view so only the dots redraw on every tick.
@MainActor @Observable
final class SlideClock {
    static let slideSeconds = 9.0

    /// Fraction of the current slide that has played, `0...1`.
    private(set) var progress = 0.0
    @ObservationIgnored var paused = false {
        didSet { if oldValue, !paused { resumed = .now } }
    }
    /// When the last pause ended: a tick never counts time from before it.
    @ObservationIgnored private var resumed = ContinuousClock.now

    /// Plays one slide from the start, then calls `advance`. Cancelled with
    /// its task when the slide changes; time spent paused is not counted.
    /// Paused, it wakes 4×/s instead of 30×/s (a film playing over Home).
    func run(advance: () -> Void) async {
        progress = 0
        let clock = ContinuousClock()
        var last = clock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(paused ? 250 : 33))
            let now = clock.now
            defer { last = now }
            guard !paused, !Task.isCancelled else { continue }
            progress = min(1, progress + Self.played(since: last, resumed: resumed, now: now) / Self.slideSeconds)
            if progress >= 1 { return advance() }
        }
    }

    /// Seconds to count for a tick at `now` after one at `last`: from the end
    /// of a pause that came between, at most 0.2 s (a stalled main thread).
    nonisolated static func played(since last: ContinuousClock.Instant, resumed: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Double {
        min(0.2, (now - max(last, resumed)) / .seconds(1))
    }
}

/// Full-bleed featured carousel (`Featured` of `Home.tsx`). It advances on
/// its own until it is looked at (pointer over it, or keyboard focus on it).
/// tvOS: it never stops for the focus, which sits on it whenever Home opens
/// (the carousel never moved there). With focus, left / right past the
/// first / last button pages through it. On touch, swipe sideways. Play / Resume start the title over
/// Home; Details (and View, for what does not play) open its page.
struct Featured: View {
    var items: [MediaItem]
    /// Fixed height; `nil` = `heroFraction` of the screen (tvOS Home sets its own).
    var height: CGFloat? = nil

    @Environment(AppModel.self) private var app: AppModel?
    @Environment(Router.self) private var router: Router?
    @Environment(AmbientState.self) private var ambient: AmbientState?
    @Environment(\.metrics) private var metrics
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var index = 0
    @State private var hover = false
    @State private var clock = SlideClock()
    @FocusState private var focus: Control?
    #if os(macOS) || os(tvOS)
    /// When the focus last moved between the buttons (paging only from where it already was).
    @State private var focusMovedAt = Date.distantPast
    #endif

    private enum Control: Hashable { case play, details }

    /// The current slide, as the person last left it (a playback, a toggle).
    private var item: MediaItem {
        let listed = items[index % items.count]
        return app?.overridden(listed) ?? listed
    }
    /// The pointer or the focus is on it: the ambient light takes its slide.
    private var lookedAt: Bool { hover || focus != nil }
    private var pausedByViewer: Bool {
        #if os(tvOS)
        false
        #else
        lookedAt
        #endif
    }
    /// Also held while another screen or the player is on top (the player's
    /// full-screen cover leaves Home enabled underneath) or the app is in the background.
    private var paused: Bool {
        pausedByViewer || !enabled || router?.player != nil || scenePhase != .active || Self.heldForCaptures
    }
    #if DEBUG
    /// `-FlickShowcase`: the first slide stays put for the screenshots.
    private static let heldForCaptures = ProcessInfo.processInfo.arguments.contains("-FlickShowcase")
    #else
    private static let heldForCaptures = false
    #endif

    private func go(_ step: Int) {
        withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) {
            index = (index % items.count + step + items.count) % items.count
        }
    }

    var body: some View {
        let item = item
        ZStack(alignment: .bottomLeading) {
            HeroBackdrop(image: item.images.backdrop).ignoresSafeArea(edges: [.top, .horizontal])
            VStack(alignment: .leading, spacing: 20) {
                slide(item)
                controls(item)
                    // The whole width: up from any card of the first shelf reaches Play / Details.
                    .tvFocusSection()
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.bottom, metrics.gutter > 40 ? 64 : 28)
        }
        .containerRelativeFrame(.vertical, alignment: .bottomLeading) { screen, _ in height ?? max(metrics.heroMinHeight, screen * metrics.heroFraction) }
        .background(alignment: .top) { statusBarScrim }
        #if !os(tvOS)
        .onHover { hover = $0 }
        #endif
        #if os(iOS)
        .simultaneousGesture(swipe)
        #endif
        .task(id: index) { await clock.run { if items.count > 1 { go(1) } } }
        .onChange(of: paused, initial: true) { _, now in clock.paused = now }
        // The featured title sets the mood while it is being looked at.
        .onChange(of: LookedAtItem(id: item.id, lookedAt: lookedAt), initial: true) { _, now in
            if now.lookedAt { ambient?.show(item) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Featured"))
    }

    /// Keeps the status bar legible over a bright backdrop.
    private var statusBarScrim: some View {
        LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 120)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }

    private struct LookedAtItem: Equatable {
        var id: ItemRef
        var lookedAt: Bool
    }

    // MARK: Slide

    private func slide(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TitleArt(item: item)
            MetaLine(item: item)
            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.flick(size: 17)).lineSpacing(5)
                    .lineLimit(3)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: 576.ui, alignment: .leading)
            }
        }
        .frame(maxWidth: 672.ui, alignment: .leading)
        .id(item.id)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)),
                                removal: .opacity.combined(with: .offset(x: -16))))
    }

    // MARK: Controls

    private func controls(_ item: MediaItem) -> some View {
        // Wide: buttons left, dots right. Narrow: dots under the buttons.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                buttons(item)
                Spacer(minLength: 0)
                dots
            }
            VStack(alignment: .leading, spacing: 20) {
                buttons(item)
                dots
            }
        }
    }

    private func buttons(_ item: MediaItem) -> some View {
        let open: () -> Void = { router?.go(.item(item.id, section: router?.section ?? "")) }
        // The page's first play button: Resume or Play, as *Resume* has it (D11).
        let play = DetailView.playButtons(item: item, resume: app?.settings.playback.resume ?? .ask).first
        return HStack(spacing: 12) {
            // One button whatever the slide: swapping two (a film's Play, a series' View)
            // under the remote dropped the focus as the carousel moved (tvOS).
            FlickButton(play?.label ?? L("View"), icon: play == nil ? "plus" : "play", iconFilled: play != nil,
                        variant: .primary, size: .lg) {
                if let play, let router { DetailView.press(play, router: router) } else { open() }
            }
            .focused($focus, equals: .play)
            FlickButton(L("Details"), icon: "info.circle", size: .lg, action: open)
                .focused($focus, equals: .details)
        }
        #if os(macOS) || os(tvOS)
        // The command arrives with the focus already moved: left from Details lands on Play
        // and must not page too. Only a press on an edge button that already had the focus pages.
        .onChange(of: focus) { focusMovedAt = .now }
        .onMoveCommand { direction in
            guard items.count > 1, Date.now.timeIntervalSince(focusMovedAt) > 0.15 else { return }
            switch direction {
            case .left: if focus == .play { go(-1) }
            case .right: if focus == .details { go(1) }
            default: break
            }
        }
        #endif
    }

    @ViewBuilder private var dots: some View {
        if items.count > 1 {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    Dot(active: i == index % items.count, clock: clock)
                        .contentShape(Rectangle().inset(by: -8))
                        .onTapGesture { withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) { index = i } }
                        .accessibilityElement()
                        .accessibilityLabel(it.title)
                        .accessibilityAddTraits(i == index % items.count ? [.isButton, .isSelected] : .isButton)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Featured titles"))
        }
    }

    #if os(iOS)
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { drag in
            guard items.count > 1, abs(drag.translation.width) > 60, abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
            go(drag.translation.width < 0 ? 1 : -1)
        }
    }
    #endif
}

/// One pastille: a dot, or a 32 pt bar that fills while its slide plays.
private struct Dot: View {
    var active: Bool
    var clock: SlideClock

    var body: some View {
        Capsule()
            .fill(active ? .white.opacity(0.25) : .white.opacity(0.3))
            .frame(width: (active ? 32 : 8).ui, height: 8.ui)
            .overlay(alignment: .leading) {
                if active {
                    GeometryReader { geo in
                        Capsule().fill(.white).frame(width: geo.size.width * clock.progress)
                    }
                }
            }
            .clipShape(Capsule())
            .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.5), value: active)
    }
}
