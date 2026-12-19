import SwiftUI
import FlickCore

/// Media cards. Shape follows content: 2:3 posters for titles, 16:9 for
/// episodes and resumable items (with progress). Focus is the one
/// spectacular thing: the card lifts (×1.1), casts a deep shadow and catches
/// a specular sheen; under a pointer it also tilts toward it (tvOS parallax).
struct MediaCard: View {
    enum Shape: Sendable { case poster, thumb }

    var item: MediaItem
    var shape: Shape
    /// Show the source server when the card lifts (only with several servers).
    var showsServer: Bool = true
    /// Fill the grid cell instead of the shelf width.
    var fluid: Bool = false
    /// Replaces opening the detail page.
    var onSelect: ((MediaItem) -> Void)? = nil

    @Environment(AppModel.self) private var app: AppModel?
    @Environment(Router.self) private var router: Router?
    @Environment(AmbientState.self) private var ambient: AmbientState?
    @Environment(\.metrics) private var metrics
    @State private var lifted = false
    #if os(tvOS)
    @Environment(\.episodeCaptions) private var episodeCaptions
    #endif

    private var shown: MediaItem { app?.overridden(item) ?? item }
    private var thumb: Bool { shape == .thumb }
    private var title: String {
        #if os(tvOS)
        if episodeCaptions, !Format.episodeLabel(shown).isEmpty { return Format.episodeLabel(shown) }
        #endif
        return thumb ? (shown.episode?.seriesTitle ?? shown.title) : shown.title
    }
    private var subtitle: String {
        #if os(tvOS)
        if episodeCaptions, !Format.episodeLabel(shown).isEmpty {
            return [shown.title, Format.runtime(ms: shown.runtimeMs)].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        #endif
        if shown.episode != nil { return "\(Format.episodeLabel(shown)) · \(shown.title)" }
        return shown.year.map(String.init) ?? ""
    }

    var body: some View {
        let shown = shown
        let source = showsServer ? app.flatMap { ServerSources.resolve([shown.id], entries: $0.servers).first } : nil
        Button { open(shown) } label: { EmptyView() }
            .buttonStyle(CardStyle(item: shown, shape: shape, title: title, subtitle: subtitle, source: source, lifted: $lifted))
            .flickFocusable { open(shown) }
            // Back from the title's page lands on this card again.
            .remembersRemoteFocus()
            .frame(width: fluid ? nil : (thumb ? metrics.thumbWidth : metrics.posterWidth))
            .frame(maxWidth: fluid ? .infinity : nil)
            .zIndex(lifted ? 1 : 0)
            #if os(iOS)
            // A long press shows the poster large above the menu.
            .contextMenu { ItemMenu(item: shown) } preview: { CardPreview(item: shown) }
            #else
            .contextMenu { ItemMenu(item: shown) }
            #endif
            .onChange(of: lifted) { _, now in if now { ambient?.show(shown) } }
            .accessibilityLabel(subtitle.isEmpty ? title : "\(title), \(subtitle)")
            .accessibilityValue(shown.user.played ? L("Watched") : "")
    }

    private func open(_ item: MediaItem) {
        if let onSelect { return onSelect(item) }
        router?.go(.item(item.id, section: router?.section ?? ""))
    }
}

#if os(tvOS)
extension EnvironmentValues {
    /// A series' episode shelf: the card reads "S1 E3", then the title and the runtime (no series name).
    @Entry var episodeCaptions = false
}
#endif

/// Draws the card; the button only reports presses.
private struct CardStyle: ButtonStyle {
    var item: MediaItem
    var shape: MediaCard.Shape
    var title: String
    var subtitle: String
    var source: ServerDescriptor?
    @Binding var lifted: Bool

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            CardFace(item: item, shape: shape, title: title, subtitle: subtitle, source: source,
                     focused: focused, hovering: hovering, pressed: configuration.isPressed)
                .onChange(of: focused || hovering, initial: true) { _, now in lifted = now }
        }
    }
}

private struct CardFace: View {
    var item: MediaItem
    var shape: MediaCard.Shape
    var title: String
    var subtitle: String
    var source: ServerDescriptor?
    var focused: Bool
    var hovering: Bool
    var pressed: Bool

    /// Pointer tilt in degrees (x: around the horizontal axis) and the
    /// sheen's light, in unit coordinates. At rest the light sits top-left,
    /// like the Apple TV idle state.
    @State private var tilt = CGSize.zero
    @State private var light = UnitPoint(x: 0.3, y: 0)

    private static let maxTilt = 9.0
    private var thumb: Bool { shape == .thumb }
    private var lifted: Bool { focused || hovering }
    private var scale: CGFloat {
        guard CardFocusTV.drawn else { return 1 }
        if pressed { return focused ? 1.04 : 0.97 }
        return focused ? 1.1 : hovering ? 1.04 : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.flick(size: 15, weight: .semibold)).foregroundStyle(.white)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.flick(size: 13)).foregroundStyle(Theme.mutedForeground)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
            #if os(tvOS)
            .modifier(TVCardLabel(focused: focused))
            #else
            .offset(y: focused ? 6 : 0)
            .opacity(lifted ? 1 : 0.78)
            #endif
        }
        .scaleEffect(scale)
        .flickAnimation(Motion.focus, value: scale)
        .flickAnimation(Motion.focus, value: focused)
        .flickAnimation(Motion.focus, value: hovering)
        .contentShape(Rectangle())
    }

    private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: (thumb ? 12 : 8).ui, style: .continuous)
        let art = thumb ? (item.images.thumb ?? item.images.backdrop ?? item.images.poster) : item.images.poster
        let progress = Format.progress(item)
        return Color.white.opacity(0.06)
            .aspectRatio(thumb ? 16.0 / 9.0 : 2.0 / 3.0, contentMode: .fit)
            .overlay {
                ArtworkImage(art, size: thumb ? .large : .card)
                if art == nil {
                    Text(title)
                        .font(.flick(size: 18, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(16)
                }
            }
            .overlay { Sheen(light: light).opacity(lifted && CardFocusTV.drawn ? 1 : 0).animation(.easeOut(duration: 0.25), value: lifted) }
            // Glass only on the card under focus: a glass surface on every card,
            // even an invisible one, costs a frame in three while scrolling.
            .overlay(alignment: .topLeading) {
                ZStack {
                    if let source, lifted {
                        ServerBadge(server: source, fontSize: 11)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .flickGlass()
                            .padding(8)
                            .transition(.opacity.combined(with: .offset(y: -4)))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: lifted)
            }
            .overlay(alignment: .topTrailing) {
                if item.user.played {
                    Image(systemName: "checkmark")
                        .font(.flick(size: 11, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 24.ui, height: 24.ui)
                        // A flat disc, not glass: see the server badge above.
                        .background(.black.opacity(0.6), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1) }
                        .padding(8.ui)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if progress > 0 {
                    Capsule().fill(.white.opacity(0.25))
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in Capsule().fill(.white).frame(width: geo.size.width * progress) }
                        }
                        .frame(height: 4.ui)
                        .padding(12.ui)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(lifted ? 0.10 : 0.06), lineWidth: 1) }
            .background { CardShadow(shape: shape, lifted: lifted && CardFocusTV.drawn) }
            .rotation3DEffect(.degrees(tilt.width), axis: (x: 1, y: 0, z: 0), perspective: 0.3)
            .rotation3DEffect(.degrees(tilt.height), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
            .modifier(PointerTilt(tilt: $tilt, light: $light, maxTilt: Self.maxTilt))
            .tvCardFocus(focused: focused, shape: shape)
            #if os(iOS)
            // iPad: the card rises under a trackpad's pointer.
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.lift)
            #endif
    }
}

#if os(iOS)
/// The long-press preview: the poster (`.large`) in 2:3, else the title's other artwork.
private struct CardPreview: View {
    var item: MediaItem

    var body: some View {
        Color.white.opacity(0.06)
            .overlay { ArtworkImage(item.images.poster ?? item.images.thumb ?? item.images.backdrop, size: .large) }
            .frame(width: 300.ui, height: 450.ui)
            .clipped()
    }
}
#endif

/// `0 32px 56px -18px` lifted / `0 10px 24px -14px` at rest: a shape inset
/// by the (negative) spread, blurred and dropped.
private struct CardShadow: View {
    var shape: RoundedRectangle
    var lifted: Bool
    var body: some View {
        shape.fill(.black)
            .padding((lifted ? 18 : 14).ui)
            .blur(radius: (lifted ? 28 : 12).ui)
            .offset(y: (lifted ? 32 : 10).ui)
            .opacity(lifted ? 0.85 : 0.6)
            .flickAnimation(Motion.focus, value: lifted)
    }
}

/// `radial-gradient(90% 70% at light, white 9 %, white 2 % 45 %, transparent 70 %)`.
private struct Sheen: View {
    var light: UnitPoint
    var body: some View {
        GeometryReader { geo in
            EllipticalGradient(stops: [.init(color: .white.opacity(0.09), location: 0),
                                       .init(color: .white.opacity(0.02), location: 0.45),
                                       .init(color: .clear, location: 0.7)],
                               center: .center)
                .frame(width: geo.size.width * 1.8, height: geo.size.height * 1.4)
                .position(x: geo.size.width * light.x, y: geo.size.height * light.y)
        }
        .allowsHitTesting(false)
    }
}

/// Tilt and sheen follow the pointer (macOS, iPad); they settle back when it leaves.
private struct PointerTilt: ViewModifier {
    @Binding var tilt: CGSize
    @Binding var light: UnitPoint
    var maxTilt: Double
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        content
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
            .onContinuousHover(coordinateSpace: .local) { phase in
                let still = reduceMotion || intensity <= 0
                switch phase {
                case .active(let p) where size.width > 0 && size.height > 0:
                    let px = min(max(p.x / size.width, 0), 1), py = min(max(p.y / size.height, 0), 1)
                    withAnimation(.interpolatingSpring(mass: 0.5, stiffness: 300, damping: 26)) {
                        tilt = still ? .zero : CGSize(width: -(py * 2 - 1) * maxTilt, height: (px * 2 - 1) * maxTilt)
                    }
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 200, damping: 30)) { light = UnitPoint(x: px, y: py) }
                default:
                    withAnimation(.interpolatingSpring(mass: 0.5, stiffness: 300, damping: 26)) { tilt = .zero }
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 200, damping: 30)) { light = UnitPoint(x: 0.3, y: 0) }
                }
            }
        #endif
    }
}

/// Non-interactive stand-in while a page of a library loads.
struct CardPlaceholder: View {
    var shape: MediaCard.Shape
    var fluid: Bool = false
    @Environment(\.metrics) private var metrics
    @Environment(\.onScreen) private var onScreen
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: shape == .thumb ? 12 : 8, style: .continuous)
                .fill(.white.opacity(0.06))
                .aspectRatio(shape == .thumb ? 16.0 / 9.0 : 2.0 / 3.0, contentMode: .fit)
            Capsule().fill(.white.opacity(0.06)).frame(height: 12).frame(maxWidth: .infinity).padding(.trailing, 40)
        }
        .opacity(pulse ? 0.5 : 1)
        .frame(width: fluid ? nil : (shape == .thumb ? metrics.thumbWidth : metrics.posterWidth))
        // Pulses only on a page that shows (`onScreen`), from the start each time.
        .task(id: onScreen) {
            guard onScreen else { return withTransaction(Transaction(animation: nil)) { pulse = false } }
            withAnimation(.easeInOut(duration: 1).repeatForever()) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    let server = ServerID()
    let movie = MediaItem(id: ItemRef(server: server, key: "1"), kind: .movie, title: "Arrival", year: 2016)
    let watched = MediaItem(id: ItemRef(server: server, key: "2"), kind: .movie, title: "Blade Runner 2049", year: 2017,
                            user: UserState(played: true))
    let episode = MediaItem(id: ItemRef(server: server, key: "3"), kind: .episode, title: "The Bells", runtimeMs: 80 * 60_000,
                            user: UserState(positionMs: 30 * 60_000),
                            episode: EpisodeInfo(seriesTitle: "Game of Thrones", seasonNumber: 8, episodeNumber: 5))
    HStack(alignment: .top, spacing: 24) {
        MediaCard(item: movie, shape: .poster)
        MediaCard(item: watched, shape: .poster)
        MediaCard(item: episode, shape: .thumb)
        CardPlaceholder(shape: .poster)
    }
    .padding(56)
    .background(Theme.background)
}
