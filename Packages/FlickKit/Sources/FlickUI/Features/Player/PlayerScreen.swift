import SwiftUI
import FlickCore
import FlickPlayer
#if os(macOS)
import AppKit
#endif

/// What has keyboard / remote focus in the player.
enum PlayerFocus: Hashable, Sendable {
    case timeline, volume
}

/// The full-window player (`PlayerView.tsx`), over the router (D9). Black
/// ground, the picture (`PlayerSurface`), the title's artwork blurred at
/// 40 % until the first frame (fading out over 0.6 s), a spinner while
/// loading or buffering, the scrims, the header with Back, the bottom bar,
/// and "Playback stopped" when the title cannot play.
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
    }

    private func open() {
        guard model == nil else { return }
        let made = PlayerModel(app: app, intent: intent)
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

    var body: some View {
        ZStack {
            picture
            chrome
            if let error = model.error { ErrorScreen(message: error) { model.leave() } }
        }
        .foregroundStyle(.white)
        #if os(macOS)
        .ignoresSafeArea()
        .pointerVisibility(visible ? .automatic : .hidden)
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
        .defaultFocus($focus, .timeline)
        .onAppear { focus = .timeline }
        .onChange(of: model.menuOpen) { _, open in
            // The menu closed (Back, the gear): the timeline takes focus
            // again once the bar is enabled (tvOS).
            if !open && focus == nil { focus = .timeline }
        }
        .onChange(of: visible) { _, shown in
            // Hidden controls give focus back to the timeline: the next
            // press lands there (the remote model's "first press").
            if !shown { focus = .timeline }
        }
    }

    // MARK: Picture

    @ViewBuilder private var picture: some View {
        PlayerSurface(layer: model.displaced ? nil : model.session.engine?.videoLayer, onWindow: windowChanged)
            .ignoresSafeArea()
            .accessibilityHidden(true)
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
                .frame(width: 56, height: 56)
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

    // MARK: Chrome

    @ViewBuilder private var chrome: some View {
        // Scrims keep the controls readable over bright video.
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
            PlayerBottomBar(model: model, focus: $focus, keys: keys, visible: visible)
                #if os(tvOS)
                // The menu keeps focus while open: Down from its last row
                // finds nothing below (the desktop's `FocusGroup boundary`).
                .disabled(model.menuOpen)
                #endif
                .overlay(alignment: .topTrailing) { menu }
                .padding(.horizontal, 32)
                .padding(.bottom, 20)
                .opacity(visible ? 1 : 0)
                .offset(y: visible ? 0 : 16)
                .flickAnimation(Motion.playerBar, value: visible)
                .allowsHitTesting(visible)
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
                PlayerMenu(model: model, listHeight: height * 0.4)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)).combined(with: .offset(y: 12)),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)).combined(with: .offset(y: 8))))
            }
        }
        .alignmentGuide(.top) { $0[.bottom] + 4 }
        .flickAnimation(Motion.panel, value: model.menuOpen)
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
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.white.opacity(0.75))
                FlickButton(L("Back"), variant: .primary, action: back)
                    .focused($backFocused)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 512)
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
private struct PlayerKeys: ViewModifier {
    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding
    @Binding var keys: Bool
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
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
            .onKeyPress(keys: [.space, .return, .upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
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

    @discardableResult
    private func press(_ key: PlayerKey) -> PlayerKeyResult {
        keys = true
        let result = model.handle(key, onTimeline: focus.wrappedValue == .timeline)
        if result == .focusTimeline { focus.wrappedValue = .timeline }
        return result
    }

    private func back() {
        if router.dialog != nil { return router.back() }
        press(.back)
    }
}
