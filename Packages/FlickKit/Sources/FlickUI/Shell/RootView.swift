import SwiftUI
import FlickCore
import FlickShelf
#if os(macOS)
import AppKit
#endif

/// The app's only view: the shell, with the shared app model, this
/// window's router and the appearance settings in the environment.
public struct RootView: View {
    private let app = AppModel.shared
    /// Per window (scene): each window navigates, and closes its dialogs, on its own.
    @State private var router = Router()
    /// Where profile avatars fly in this window (picker ↔ shell).
    @Namespace private var avatarFlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The intro run this window has shown (`App.tsx` `shown`): -1, so the
    /// launch's (0) plays, unless another window has already played it.
    @State private var introShown = AppModel.shared.intro.launchPlayed ? AppModel.shared.intro.run : -1
    /// This window's actions from the game controllers (`nav/input.ts`).
    @State private var input = InputRouter()
    /// This window's focus for the arrows and the controllers (macOS, iPad).
    @State private var focus = SpatialFocus()
    #if os(macOS)
    @Environment(\.appearsActive) private var active
    #else
    @Environment(\.scenePhase) private var scenePhase
    private var active: Bool { scenePhase == .active }
    #endif

    public init() {}

    public var body: some View {
        let appearance = app.settings.appearance
        ZStack {
            // Out of reach under the picker: focus, keys and VoiceOver stay on it.
            Shell()
                .disabled(app.showsPicker)
                .accessibilityHidden(app.showsPicker)
            // "Who's watching?" covers the app, outside the shell (D9), with
            // its own messages and dialogs above it.
            if app.showsPicker {
                ProfilePicker(services: pickerServices, actions: .of(app, window: router), pick: app.pickerPick ?? pickerPick)
                    .modifier(ToastHost())
                    .flickDialogHost()
                    // Above the shell for the spatial focus, its dialogs above it.
                    .environment(\.focusLayer, 1)
                    .transition(.opacity)
                    .zIndex(1)
                #if os(macOS)
                // The picker covers the shell's title island: its own, so the window keeps its buttons.
                TitleIsland(hidden: app.frame)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .ignoresSafeArea()
                    .zIndex(1.5)
                #endif
            }
            // Over everything, the picker included: at launch, and each time
            // `app.intro.play` asks; the app starts and loads underneath.
            let run = app.intro.run
            if introShown != run {
                LaunchIntro { introShown = run; app.intro.finished() }
                    .id(run)
                    .zIndex(2)
            }
        }
        .animation(Motion.reduced(Motion.enter, intensity: appearance.animationIntensity, reduceMotion: reduceMotion), value: app.showsPicker)
        // R-C4-1: nothing moves under the intro (`LaunchIntro.tsx` swallows every action).
        .onInput(enabled: introShowing, pinned: true) { _ in true }
        // The shell is out of reach under "Who's watching?" too (disabled, and a layer
        // down): the picker's moves and presses go on; View still toggles Flick Frame.
        .onInput(enabled: app.showsPicker, pinned: true) { action in
            switch action {
            case .menu, .move, .activate, .playPause: false
            case .back, .seek, .tab: true
            }
        }
        .environment(\.introShowing, introShowing)
        .environment(\.inputRouter, input)
        .environment(\.spatialFocus, focus)
        #if !os(tvOS)
        .modifier(PointerHidesFocus(focus: focus))
        #endif
        // The active window takes the controllers and the keyboard; Back, View
        // and the spatial focus are its own (`GlobalActions`).
        .onChange(of: active, initial: true) { _, active in
            // Leaving the screen (or the app being put away): no settings change waits for a write.
            guard active else { return app.flushSettings() }
            openRoomPlayer()
            input.fallback = InputRouter.global(app: app, window: router, focus: focus)
            GamepadInput.shared.attach(input, app: app)
            #if !os(tvOS)
            KeyboardInput.shared.attach(input, window: router, focus: focus)
            #endif
        }
        .environment(app)
        .environment(router)
        // The menus act on the active window (`FlickCommands`).
        .focusedSceneValue(\.windowRouter, router)
        .environment(app.ambient)
        .environment(app.registry)
        .environment(\.imageLoader, app.images)
        .environment(\.profileAvatars, profileAvatars)
        .environment(\.profileAvatarFlight, avatarFlight)
        .environment(\.frostedGlass, appearance.blur)
        .environment(\.animationIntensity, appearance.animationIntensity)
        .foregroundStyle(.white)
        .tint(.white)
        .preferredColorScheme(.dark)
        .task { await app.start() }
        // A `flick://` link from the Top Shelf: the title's page, or its playback (§3.7).
        // A `flickserver://` link: Settings › Flick Server › Connection with the field filled (D-C5-9).
        .onOpenURL { url in
            if url.scheme?.lowercased() == ShelfLink.scheme {
                Task { await openShelfLink(ShelfLink(url: url)) }
            } else {
                router.openInvitation(url)
            }
        }
        #if os(macOS)
        // An open window takes the link: without this every link opened a new window.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #endif
        // The profile in use changed: this window goes back to Home (its
        // pages are built afresh by `RouteStack`), the player included;
        // the window whose Settings › Profiles made the change stays there,
        // and a sheet opened from the picker stays to finish (`follow`).
        .onChange(of: app.profileEpoch) { app.follow(profileChangeIn: router) }
        // No player across a switch: it closes as the screen fades out.
        .onChange(of: app.switchPhase) { _, phase in if phase == .leaving { router.closePlayer() } }
        // "Who's watching?" replaces the app: no player stays open under it.
        .onChange(of: app.showsPicker, initial: true) { _, shown in if shown { router.closePlayer() } }
        // The watch room asks for its title: the active window opens the player on it.
        .onChange(of: app.watch.openRequest) { openRoomPlayer() }
        #if DEBUG
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-FlickDemoProfiles") || args.contains("-FlickDemoPickerPin") { app.showsPicker = true }
            if args.contains("-FlickDemoEditor") { router.go(.settings(section: SettingsSection.profiles.rawValue)) }
            if args.contains("-FlickDemoDownloads") { router.go(.settings(section: "flickserver", tab: "downloads")) }
            if args.contains("-FlickDemoWatch") { router.go(.watch) }
            if args.contains("-FlickDemoAdmin") { router.go(.admin) }
            if args.contains("-FlickDemoDiagnostics") { router.go(.debug) }
            if args.contains("-FlickDemoServers") { router.go(.settings(section: "servers")) }
            if let i = args.firstIndex(of: "-FlickDemoPreferences") {
                router.go(.settings(section: i + 1 < args.count && args[i + 1] == "root" ? nil : "playback", personal: true))
            }
            if let i = args.firstIndex(of: "-FlickDemoSettings"), i + 1 < args.count {
                router.go(.settings(section: args[i + 1] == "licenses" ? "advanced" : args[i + 1] == "root" ? nil : args[i + 1]))
            }
            if args.contains("-FlickDemoLibraries") { router.go(.libraries(kind: nil)) }
            if args.contains("-FlickDemoMovies") { router.go(.libraries(kind: .movies)) }
            if args.contains("-FlickDemoDetail") { router.go(.item(DetailDemo.filmRef, section: "home")) }
            if args.contains("-FlickDemoSeries") { router.go(.item(DetailDemo.seriesRef, section: "home")) }
            if args.contains("-FlickDemoFavorites") || args.contains("-FlickDemoFavoritesEmpty") { router.go(.favorites) }
            if args.contains("-FlickDemoPerson") { router.go(.person(ItemRef(server: HomeDemo.server, key: "p0"), name: "Amy Adams", from: HomeDemo.ref(0))) }
            if args.contains("-FlickDemoSearch") || args.contains("-FlickDemoSearchResults") { router.go(.search) }
            if args.contains("-FlickDemoGenre") { router.go(.search); router.go(.genre(.movie, "Science Fiction")) }
            if args.contains("-FlickDemoGrid") || args.contains("-FlickDemoScrolled"), let first = LibraryDemo.libraries.first?.libraries.first {
                router.go(.libraries(kind: nil))
                router.go(.library(first.id))
            }
            // Last: going anywhere closes it.
            if args.contains("-FlickDemoSwitcher") { router.openSwitcher() }
        }
        // `-FlickDemoPlayer <file>`: the player on a local file (`PlayerDemo`).
        .task { await PlayerDemo.start(app: app, router: router) }
        #if os(macOS)
        // `-FlickSnapshot <file.png>`: the window as a picture after a while (no screen-recording permission needed).
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard let at = args.firstIndex(of: "-FlickSnapshot"), at + 1 < args.count else { return }
            try? await Task.sleep(for: .seconds(14))
            guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[at + 1]))
        }
        #endif
        #endif
    }
}

extension InputRouter {
    /// What no screen takes (`GlobalActions` in `App.tsx`, `dispatch` in
    /// `input.ts`): View toggles Flick Frame (nothing on tvOS, always in it),
    /// Back is the window's, moves and A go to its spatial focus.
    static func global(app: AppModel, window: Router, focus: SpatialFocus? = nil) -> Handler {
        { action in
            switch action {
            case .menu:
                Task { await app.toggleFrame() }
                return true
            case .back:
                window.back()
                return true
            case .move(let direction):
                return focus?.move(direction) ?? false
            case .activate:
                return focus?.activate() ?? false
            default:
                return false
            }
        }
    }
}

extension EnvironmentValues {
    /// The launch intro covers this window: nothing under it claims the remote's focus.
    @Entry var introShowing = false
}

extension RootView {
    /// The launch intro covers this window (`LaunchIntro.skips`: none at all).
    private var introShowing: Bool {
        introShown != app.intro.run
            && !LaunchIntro.skips(intensity: app.settings.appearance.animationIntensity, reduceMotion: reduceMotion)
    }

    /// The player on the title the watch room asks for, in place of the one open (`WatchEvents.tsx`).
    private func openRoomPlayer() {
        guard active, let item = app.watch.takeOpenRequest() else { return }
        let intent = PlayIntent(item: item, lookForPrerolls: false)
        // That same player is on screen but not playing (stopped, failed): an
        // equal intent would change nothing, so it closes and a new one opens.
        guard router.player == intent else { return router.play(intent) }
        router.closePlayer()
        Task { @MainActor [router] in router.play(intent) }
    }

    /// A Top Shelf link: once the servers are restored (a link may launch the
    /// app), the title's page, and for Play the player over it from where
    /// *Resume* says (the page's first play button). A server or title gone:
    /// Home and a message, as for a malformed link (`nil`). Under "Who's watching?" nothing plays.
    private func openShelfLink(_ link: ShelfLink?) async {
        for _ in 0..<100 where !app.ready {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        let ref = link.map { ItemRef(server: ServerID(uuid: $0.server), key: $0.key) }
        guard let link, let ref, app.ready, let found = try? await app.catalog.item(ref) else {
            router.go(.home)
            return app.show(L("This title is no longer available."))
        }
        router.go(.item(ref, section: "home"))
        guard case .play = link, !app.showsPicker,
              let button = DetailView.playButtons(item: app.overridden(found), resume: app.settings.playback.resume).first
        else { return }
        // In a room only the host picks the title (`DetailActions.start`).
        if DetailView.guestMustWait(room: app.watch.room) { return app.show(L("Only the host can choose what the room watches.")) }
        DetailView.press(button, router: router)
    }

    /// The picker's profiles and switch: the app's, or in debug builds
    /// `-FlickDemoProfiles` / `-FlickDemoPickerPin` the sample ones.
    private var pickerServices: ProfilePickerModel.Services {
        #if DEBUG
        if ProfilesDemo.isOn { return ProfilesDemo.services(app) }
        #endif
        return .live(app)
    }

    private var pickerPick: ProfileID? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemoPickerPin") { return ProfilesDemo.cards.first?.id }
        #endif
        return nil
    }

    private var profileAvatars: ProfileAvatarSource {
        #if DEBUG
        if ProfilesDemo.isOn || ProfilesDemo.inShell { return ProfilesDemo.avatars }
        #endif
        return app.profileAvatars
    }
}

/// The screens' fade during a profile switch (`Shell.tsx` on
/// `useProfileSwitch`): out in 200 ms while the profile changes, then the
/// new profile's screen rises 10 pt and fades in; `finishSwitch` once it is
/// there. A refused switch fades the screen back. Opacity only: a blur over
/// the screens would take the glass panels' own blur away.
struct ProfileSwitchFade: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hidden = false
    /// The screen about to fade in starts 10 pt lower.
    @State private var low = false

    /// `ease: [0.4, 0, 1, 1]` over `LEAVE_MS`.
    private static let leave = Animation.timingCurve(0.4, 0, 1, 1, duration: 0.2)

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .offset(y: low ? 10 : 0)
            .onChange(of: app.switchPhase) { _, phase in
                let animation = Motion.reduced(phase == .leaving ? Self.leave : Motion.enter, intensity: intensity, reduceMotion: reduceMotion)
                switch phase {
                case .leaving:
                    guard let animation else { return hidden = true }
                    withAnimation(animation) { hidden = true } completion: { if app.switchPhase != .idle { low = true } }
                case .entering:
                    guard let animation else {
                        (hidden, low) = (false, false)
                        return app.finishSwitch()
                    }
                    withAnimation(animation) { (hidden, low) = (false, false) } completion: {
                        if app.switchPhase == .entering { app.finishSwitch() }
                    }
                case .idle:
                    // Refused, or another window finished first.
                    guard hidden || low else { return }
                    withAnimation(animation) { (hidden, low) = (false, false) }
                }
            }
    }
}
