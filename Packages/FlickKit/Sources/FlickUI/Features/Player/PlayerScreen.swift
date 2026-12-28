import SwiftUI
import FlickCore
import FlickPlayer
#if os(macOS)
import AppKit
#endif

/// What has keyboard / remote focus in the player.
enum PlayerFocus: Hashable, Sendable {
    case timeline, volume
    /// Play / Pause: up from the timeline lands there (tvOS).
    case transport
    /// The Episodes button: Back from its panel lands there.
    case episodes
    /// A Skip button, Up Next's Next Episode: the remote lands on them as they come.
    case skip, nextUp
    #if os(tvOS)
    /// A tab of the info panel (`PlayerInfoPanelTV`). Only Back closes the panel: up from a tab does nothing.
    case infoTab(PlayerInfoPanelTV.Tab)
    #endif
}

/// The full-window player (`PlayerView.tsx`), over the router (D9). Black
/// ground, the picture (`PlayerSurface`), the title's artwork blurred at
/// 40 % until the first frame (fading out over 0.6 s), a spinner while
/// loading or buffering, the scrims, the header with Back, the bottom bar,
/// and "Playback stopped" when the title cannot play. Over the picture,
/// bottom right: the Skip buttons and Up Next. The window's full screen
/// (macOS) and the iPhone's landscape follow `PlayerFullscreen`.
///
/// The controls hide after 3.5 s of playback (`PlayerModel.poke`); the
/// pointer hides with them (macOS). Input follows the desktop's remote model
/// (`PlayerModel.handle`): `onKeyPress` (Space, arrows, Return) on macOS and
/// iPad, Escape through the window's cancel action; the Siri Remote through
/// `onMoveCommand`, `onPlayPauseCommand` and `onExitCommand`, with the
/// timeline focused by default.
struct PlayerScreen: View {
    let intent: PlayIntent
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var model: PlayerModel?
    #if os(tvOS)
    @State private var criteria: WindowDisplayCriteria?
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model { PlayerContent(model: model) }
        }
        .onAppear(perform: open)
        .onDisappear(perform: close)
        // Playback in the menu bar (`FlickCommands`).
        .focusedSceneValue(\.playerModel, model)
    }

    private func open() {
        guard model == nil else { return }
        #if DEBUG
        let made = PlayerModel(app: app, intent: intent, pip: PlayerDemo.pictureInPicture(app.player), airPlay: PlayerDemo.airPlay(app.player), nowPlaying: .shared)
        #else
        let made = PlayerModel(app: app, intent: intent, nowPlaying: .shared)
        #endif
        // Only while this playback is the router's: a screen replaced by
        // another playback never closes the new one as it goes.
        made.onClose = { [router, intent] in if router.player == intent { router.closePlayer() } }
        #if os(tvOS)
        // *Match frame rate and dynamic range* sets the window's display
        // criteria at every load (D12); the surface gives the window.
        let target = WindowDisplayCriteria()
        criteria = target
        app.player.displayCriteria = target
        #endif
        model = made
        made.start()
        #if DEBUG
        Task { await PlayerDemo.openMenu(made) }
        #endif
    }

    /// Back, the end of the title or another page: the title stops (Stop report).
    private func close() {
        model?.leave()
        #if os(tvOS)
        if let criteria, app.player.displayCriteria === criteria { app.player.displayCriteria = nil }
        #endif
    }
}

/// The screen over one `PlayerModel`.
private struct PlayerContent: View {
    let model: PlayerModel
    @Environment(AppModel.self) private var app
    @FocusState private var focus: PlayerFocus?
    /// Keys or the remote drive the player (focus shows); the pointer clears it.
    @State private var keys: Bool = {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }()

    private var visible: Bool { model.chromeVisible }
    /// The window's height: the menu's lists scroll past 40 % of it.
    @State private var height: CGFloat = 800
    /// The pointer is over the window (the mini player's overlay shows).
    @State private var hovering = false
    #if os(tvOS)
    /// Swipes on the remote move a preview playhead (`PlayerModel.scrub`).
    @State private var surface = RemoteTouchSurface()
    #endif

    var body: some View {
        ZStack {
            picture
            #if os(macOS)
            if model.miniPlayer {
                PiPOverlay(model: model, visible: hovering || model.phase == .paused)
            } else {
                if let route = model.casting { CastingOverlay(route: route, item: model.item) }
                scrims
                prompts
                chrome
            }
            #else
            if let route = model.casting { CastingOverlay(route: route, item: model.item) }
            scrims
            prompts
            chrome
            #if os(tvOS)
            infoPanel
            room
            #endif
            #endif
            if let error = model.error { ErrorScreen(message: error) { model.leave() } }
        }
        .foregroundStyle(.white)
        #if os(macOS)
        .ignoresSafeArea()
        // The mini player never hides the pointer (the desktop's `!pip`).
        .pointerVisibility(visible || model.miniPlayer ? .automatic : .hidden)
        .onHover { hovering = $0 }
        // The title island (`TitleIsland`) fades with the controls, and stays away from the mini player.
        .preference(key: TitleIslandHiddenKey.self, value: !visible || model.miniPlayer)
        #endif
        .contentShape(Rectangle())
        .onTapGesture {
            model.poke()
            if focus == nil { focus = .timeline }
        }
        #if !os(tvOS)
        .onContinuousHover { phase in
            guard case .active = phase else { return }
            keys = false
            model.poke()
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .modifier(PlayerKeys(model: model, focus: $focus, keys: $keys))
        .modifier(PlayerFullscreen(model: model))
        .defaultFocus($focus, .timeline)
        .onAppear { focus = .timeline }
        .onChange(of: model.panelOpen) { _, open in
            // A panel closed (Back, its button, an episode picked): the
            // timeline takes focus again once the bar is enabled (tvOS).
            if !open && focus == nil { focus = .timeline }
        }
        #if !os(tvOS)
        .onChange(of: focus) { _, now in
            // Focus asked of a button that cannot take it (macOS and iPad
            // without Full Keyboard Access) must not leave the player's
            // keys without a focused view: back to the timeline. Not under
            // a panel (its rows hold focus) nor "Playback stopped" (its Back).
            // Not on tvOS: there `nil` is a button without a tag (Back 10 s),
            // and the remote was sent back to the timeline from it.
            if now == nil && !model.panelOpen && model.error == nil { focus = .timeline }
        }
        #endif
        // The room ended or was left: its card goes with it.
        .onChange(of: app.watch.room == nil) { _, gone in
            if gone { model.roomPanel = nil }
        }
        .onChange(of: visible) { _, shown in
            // Hidden controls give focus back to the timeline: the next
            // press lands there (the remote model's "first press"). A Skip
            // or Up Next button stays on screen and keeps it.
            if !shown && focus != .skip && focus != .nextUp { focus = .timeline }
        }
        #if os(tvOS)
        // The touch surface scrubs while the timeline has focus with the controls up.
        .onChange(of: focus == .timeline && visible && !model.panelOpen, initial: true) { _, on in
            // A preview left behind (focus moved, a panel opened) is dropped, never committed later.
            guard on else {
                surface.stop()
                model.cancelScrub()
                return
            }
            surface.start { [model] dx in
                if model.scrub == nil { model.beginScrub() }
                model.moveScrub(dx: dx)
            }
        }
        .onDisappear { surface.stop() }
        #endif
    }

    // MARK: Picture

    @ViewBuilder private var picture: some View {
        PlayerSurface(layer: model.displaced ? nil : model.session.engine?.videoLayer, onWindow: windowChanged)
            .ignoresSafeArea()
            .accessibilityHidden(true)
        #if os(macOS)
        if model.miniPlayer {
            // The mini player is its own drag handle; a double click returns
            // to the full player (`pipMouseDown`).
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .gesture(WindowDragGesture())
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.exitMiniPlayer() })
                .allowsWindowActivationEvents(true)
                .accessibilityHidden(true)
        } else {
            // A double click on the picture (not on a control) toggles full
            // screen; each click still shows the controls, at once.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .gesture(TapGesture(count: 2)
                    .onEnded { if !model.pipActive { model.toggleFullscreen() } }
                    .simultaneously(with: TapGesture().onEnded {
                        model.poke()
                        if focus == nil { focus = .timeline }
                    }))
                .accessibilityHidden(true)
        }
        #elseif os(iOS)
        PlayerTouch(model: model) {
            model.poke()
            if focus == nil { focus = .timeline }
        }
        #endif
        // Before the first frame, the artwork stands in for the video.
        ZStack {
            if !model.started, let item = model.item {
                ZStack {
                    Color.black
                    if let art = item.images.backdrop ?? item.images.thumb {
                        ArtworkImage(art, size: .hero).opacity(0.4).blur(radius: 4)
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .flickAnimation(.easeInOut(duration: 0.6), value: model.started)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        if (model.phase == .loading || model.phase == .buffering) && model.error == nil {
            Spinner()
                .frame(width: 56.ui, height: 56.ui)
                .background(Circle().fill(.black.opacity(0.45)))
                .accessibilityLabel(L("Loading"))
        }
    }

    #if os(macOS)
    private func windowChanged(_ window: NSWindow?) {
        // The capability report's id for this screen (`DisplayProbe.screenID`).
        let number = window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        if let number { model.displayID = String(number.uint32Value) }
    }
    #elseif os(tvOS)
    private func windowChanged(_ window: UIWindow?) {
        (model.session.displayCriteria as? WindowDisplayCriteria)?.window = window
    }
    #else
    private func windowChanged(_ window: UIWindow?) {}
    #endif

    // MARK: Skip and Up Next

    /// Bottom right, over the bar's band, with or without the controls.
    @ViewBuilder private var prompts: some View {
        ChatBanner()
        SkipButton(model: model, focus: $focus)
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if model.nextUpVisible, let next = model.next {
                NextUpCard(next: next, countdown: model.countdown, total: model.countdownTotal, focus: $focus, held: model.panelOpen,
                           showControls: { model.poke() },
                           onPlay: { model.playNext() },
                           onDismiss: {
                               // The controls show first: a hidden bar cannot take the remote (`TakesRemoteFocus`).
                               model.poke()
                               model.dismissNextUp()
                               focus = .timeline
                               Task { @MainActor in
                                   await Task.yield()
                                   focus = .timeline
                               }
                           })
                    .transition(.opacity.combined(with: .offset(x: 40)))
            }
        }
        .padding(.trailing, 32)
        .padding(.bottom, SkipButton.bottomInset)
        // The desktop's spring 260 / 30, the same as the panels'.
        .flickAnimation(Motion.panel, value: model.nextUpVisible)
        .disabled(model.error != nil)
    }

    // MARK: Chrome

    /// Scrims keep the controls readable over bright video; Skip and Up
    /// Next sit above them, the bar and its panels above those.
    private var scrims: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.45), location: 0),
            .init(color: .clear, location: 0.16),
            .init(color: .clear, location: 0.62),
            .init(color: .black.opacity(0.72), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
        .opacity(visible ? 1 : 0)
        .flickAnimation(.easeInOut(duration: 0.4), value: visible)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var chrome: some View {
        #if os(macOS)
        // The hidden title bar's band still drags the window.
        VStack { WindowDragStrip(); Spacer() }
        #endif

        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.clear
                #if !os(tvOS)
                // Menu is Back on the remote; this is for the pointer and touch.
                if visible {
                    FlickButton(icon: "chevron.left", variant: .ghost, size: .iconSmall, label: L("Back")) { model.leave() }
                        .background(Circle().fill(.black.opacity(0.3)))
                        .padding(.horizontal, 32)
                        .padding(.top, 24)
                        .transition(.opacity.combined(with: .offset(y: -12)))
                }
                #endif
            }
            .flickAnimation(.easeInOut(duration: 0.3), value: visible)
            PlayerBottomBar(model: model, focus: $focus, keys: $keys, visible: visible)
                #if os(tvOS)
                // A panel keeps focus while open: Down from its last row
                // finds nothing below (the desktop's `FocusGroup boundary`).
                .disabled(model.panelOpen)
                #endif
                #if os(tvOS)
                // No menu on tvOS (the info panel), and the room is a side panel.
                .overlay(alignment: .topTrailing) { episodes }
                #else
                .overlay(alignment: .topTrailing) { menu }
                .overlay(alignment: .topTrailing) { episodes }
                .overlay(alignment: .topTrailing) { room }
                #endif
                .padding(.horizontal, 32)
                .padding(.bottom, 20)
                .opacity(visible ? 1 : 0)
                .offset(y: visible ? 0 : 16)
                .flickAnimation(Motion.playerBar, value: visible)
                // Not on tvOS: no touch there, hit testing only gates focus, and the
                // hidden bar must take it back when a focused Skip / Up Next goes
                // away (else nothing in the player has focus and the remote is dead).
                #if !os(tvOS)
                .allowsHitTesting(visible)
                #endif
                .accessibilityHidden(!visible)
        }
        .disabled(model.error != nil)
    }
}

extension PlayerContent {
    /// The player menu, 4 pt above the bar on the right (`PlayerMenu`): it
    /// grows from its bottom-right corner.
    @ViewBuilder fileprivate var menu: some View {
        ZStack {
            if model.menuOpen {
                PlayerMenu(model: model, listHeight: height * 0.4, maxHeight: max(160, height - 130))
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)).combined(with: .offset(y: 12)),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)).combined(with: .offset(y: 8))))
            }
        }
        .alignmentGuide(.top) { $0[.bottom] + 4 }
        .flickAnimation(Motion.panel, value: model.menuOpen)
    }

    #if os(tvOS)
    /// The info panel across the top (`PlayerInfoPanelTV`), in place of the menu.
    @ViewBuilder fileprivate var infoPanel: some View {
        ZStack(alignment: .top) {
            Color.clear
            if model.infoPanelOpen {
                PlayerInfoPanelTV(model: model, focus: $focus, height: height * 0.4)
                    .padding(.horizontal, 32)
                    .padding(.top, 20)
                    .transition(.opacity.combined(with: .offset(y: -24)))
            }
        }
        .flickAnimation(Motion.panel, value: model.infoPanelOpen)
        .disabled(model.error != nil)
    }

    /// The room (`RoomPanel`) as a side panel at the top right.
    @ViewBuilder fileprivate var room: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
            if let tab = model.shownPanel, let room = app.watch.room {
                RoomPanel(room: room, tab: tab, maxHeight: height - 40) {
                    model.togglePanel(.chat)
                    // As Back does: the bar is disabled until the panel is gone, so ask twice.
                    focus = .timeline
                    Task { @MainActor in
                        await Task.yield()
                        focus = .timeline
                    }
                }
                    .padding(.trailing, 32)
                    .padding(.vertical, 20)
                    .transition(.opacity.combined(with: .offset(x: 40)))
            }
        }
        .flickAnimation(Motion.panel, value: model.shownPanel)
        .disabled(model.error != nil)
    }
    #else
    /// The room card (`RoomPanel`), where the menu opens.
    @ViewBuilder fileprivate var room: some View {
        ZStack {
            if let tab = model.shownPanel, let room = app.watch.room {
                RoomPanel(room: room, tab: tab, maxHeight: height * 0.5)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)).combined(with: .offset(y: 12)),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)).combined(with: .offset(y: 8))))
            }
        }
        .alignmentGuide(.top) { $0[.bottom] + 4 }
        .flickAnimation(Motion.panel, value: model.shownPanel)
    }
    #endif

    /// The Episodes panel, where the menu opens and moving the same way
    /// (`EpisodesPanel`): an episode picked plays in place; the one playing
    /// closes the panel.
    @ViewBuilder fileprivate var episodes: some View {
        ZStack {
            if model.episodesOpen, let info = model.item?.episode, let series = info.series {
                EpisodesPanel(series: series, season: info.season, currentID: model.intent.item, listHeight: height * 0.45) { id in
                    model.poke()
                    if id == model.intent.item { model.episodesOpen = false } else { model.switchTo(id) }
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)).combined(with: .offset(y: 12)),
                    removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)).combined(with: .offset(y: 8))))
            }
        }
        .alignmentGuide(.top) { $0[.bottom] + 4 }
        .flickAnimation(Motion.panel, value: model.episodesOpen)
    }
}

#if os(iOS)
/// The picture under the finger (iPhone and iPad). A tap shows the controls.
/// A double tap on the left / right third jumps 10 s back / forward; each
/// further double tap on that side less than 600 ms after the last adds 10 s
/// (`TapSeek`), shown by `SeekRipple`, and the player seeks once, by the
/// total, when the taps stop (in a room, the room hears one seek). A jump
/// still gathering when the title changes is dropped. A pinch out fills the
/// screen, a pinch in shows the whole picture again.
private struct PlayerTouch: View {
    let model: PlayerModel
    let onTap: () -> Void
    @State private var width: CGFloat = 0
    /// The jump gathering, until `TapSeek.window` passes without a tap.
    @State private var pending: TapSeek?
    @State private var lastTap: ContinuousClock.Instant?
    /// One per counted tap: a light impact each.
    @State private var counted = 0
    @State private var landing: Task<Void, Never>?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // The double tap first: a single tap shows the controls once the
            // double tap has failed (the system's double-tap delay, ~0.3 s).
            .gesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture()).onEnded { value in
                switch value {
                case .first(let tap): doubleTap(at: tap.location)
                case .second: onTap()
                }
            })
            .simultaneousGesture(MagnifyGesture().onEnded { value in
                let scale = value.magnification
                if scale > 1.1 && !model.fill || scale < 0.9 && model.fill { model.toggleFill() }
            })
            .overlay {
                if let pending { SeekRipple(seek: pending).ignoresSafeArea().transition(.opacity) }
            }
            .flickAnimation(.easeOut(duration: 0.2), value: pending == nil)
            .sensoryFeedback(.impact(weight: .light), trigger: counted)
            .accessibilityHidden(true)
            .onDisappear { landing?.cancel() }
            // Never lands on the next title.
            .onChange(of: model.intent.item) {
                landing?.cancel()
                pending = nil
            }
    }

    private func doubleTap(at point: CGPoint) {
        guard let side = TapSeek.zone(x: point.x, width: width) else { return onTap() }
        count(side)
    }

    private func count(_ side: TapSeek.Side) {
        let now = ContinuousClock.now
        // The other side: the jump gathered so far lands first.
        if let pending, pending.side != side { land(pending) }
        pending = (pending ?? TapSeek(side: side, totalMs: 0)).adding(tapAt: now, last: lastTap)
        lastTap = now
        counted += 1
        landing?.cancel()
        landing = Task {
            do { try await Task.sleep(for: TapSeek.window) } catch { return }
            if let pending { land(pending) }
        }
    }

    /// One seek by the whole jump, never past the start or the end.
    private func land(_ seek: TapSeek) {
        pending = nil
        let from = model.shownPositionMs()
        let to = seek.target(fromMs: from, durationMs: model.durationMs)
        if to != from { model.seek(by: to - from) }
    }
}
#endif

/// The video is on an AirPlay receiver: the desktop's `CastOverlay` (its
/// icon in a circle, "Casting to …", the title and its subtitle) over a
/// black ground at 90 %. The bar under it keeps the transport and the
/// timeline (the desktop's overlay draws its own).
private struct CastingOverlay: View {
    var route: AirPlayRoute
    var item: MediaItem?

    var body: some View {
        ZStack {
            Color.black.opacity(0.9).ignoresSafeArea()
            VStack(spacing: 24) {
                Image(systemName: "airplayvideo")
                    .font(.flick(size: 28))
                    .frame(width: 64.ui, height: 64.ui)
                    .background(Circle().fill(.white.opacity(0.1)))
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(route.name.map { L("Casting to \($0)") } ?? L("Casting to an AirPlay device"))
                        .font(.flick(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    if let item {
                        Text(item.episode.flatMap(\.seriesTitle) ?? item.title)
                            .font(.flick(size: 24, weight: .bold))
                            .tracking(-0.5)
                        if let subtitle = PlayerBottomBar.subtitle(item) {
                            Text(subtitle)
                                .font(.flick(size: 15))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 544.ui)
            .padding(32)
            .accessibilityElement(children: .combine)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// "Playback stopped": why, and Back.
private struct ErrorScreen: View {
    var message: String
    var back: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 16) {
                Text(L("Playback stopped"))
                    .font(.flick(size: 24, weight: .bold))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.white.opacity(0.75))
                FlickButton(L("Back"), variant: .primary, action: back)
                    .focused($backFocused)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 512.ui)
            .padding(32)
        }
        // The remote lands on Back (the desktop's `autoFocus` group).
        .defaultFocus($backFocused, true)
        .onAppear { backFocused = true }
    }

    @FocusState private var backFocused: Bool
}

/// The keys and remote buttons of the player, through `PlayerModel.handle`.
/// A dialog open over the player takes Back first (D9).
struct PlayerKeys: ViewModifier {
    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding
    @Binding var keys: Bool
    @Environment(Router.self) private var router
    @Environment(\.spatialFocus) private var spatialFocus

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .onInput(perform: input)
            .onMoveCommand { direction in
                switch direction {
                case .up: press(.move(.up))
                case .down: press(.move(.down))
                case .left: press(.move(.left))
                case .right: press(.move(.right))
                @unknown default: break
                }
            }
            .onPlayPauseCommand { press(.playPause) }
            .onExitCommand { back() }
        #else
        content
            .onInput(perform: input)
            .onKeyPress(keys: [.space, .return, .upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                // A text field (the room chat) keeps its keys: this handler sees them before it does.
                if spatialFocus?.typing == true { return .ignored }
                let mapped: PlayerKey = switch key.key {
                case .space: .playPause
                case .return: .activate
                case .upArrow: .move(.up)
                case .downArrow: .move(.down)
                case .leftArrow: .move(.left)
                default: .move(.right)
                }
                return press(mapped) == .ignored ? .ignored : .handled
            }
            .background {
                // Escape (and ⌘[) whatever has focus: the shell's Back is off while the player is open.
                Group {
                    Button(L("Back")) { back() }.keyboardShortcut(.cancelAction)
                    Button(L("Back")) { back() }.keyboardShortcut("[", modifiers: .command)
                }
                .focusable(false)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        #endif
    }

    /// A game controller's actions (`InputRouter`; on tvOS only the bumpers'
    /// seeks get here, the system sends the rest as remote commands).
    private func input(_ action: InputAction) -> Bool {
        switch action {
        case .playPause: return press(.playPause) != .ignored
        case .activate: return press(.activate) != .ignored
        case .move(let direction): return press(.move(direction)) != .ignored
        case .back:
            back()
            return true
        case .seek(let seconds):
            // Always the player's: the bumpers never switch tabs under it.
            keys = true
            model.poke()
            model.seek(by: Int((seconds * 1000).rounded()))
            return true
        case .tab, .menu:
            return false
        }
    }

    @discardableResult
    private func press(_ key: PlayerKey) -> PlayerKeyResult {
        keys = true
        let result = model.handle(key, onTimeline: focus.wrappedValue == .timeline)
        switch result {
        case .focusTimeline: focus.wrappedValue = .timeline
        case .focusEpisodes: focus.wrappedValue = .episodes
        case .focusTransport: focus.wrappedValue = .transport
        case .handled, .ignored: break
        }
        return result
    }

    private func back() {
        if router.dialog != nil { return router.back() }
        press(.back)
    }
}
