import SwiftUI

/// Flick Frame (`Shell.tsx` with `frame`): the ambient backdrop, the
/// screens and the floating tab bar over them, everything at the Frame
/// scale. Always on tvOS; on macOS and iPad while Flick Frame is on.
struct FrameShell: View {
    /// *Exit Flick Frame* at the end of the bar (never on tvOS).
    var showsExit = false
    var exit: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.introShowing) private var introShowing
    #if os(tvOS)
    @Environment(\.resetFocus) private var resetFocus
    #endif
    @Namespace private var scope
    /// The bar's entry under focus; `nil` while focus is elsewhere.
    @FocusState private var focus: String?
    /// The page on screen is scrolled past 40 pt (`PageScrolledKey`).
    @State private var scrolled = false
    /// Bumped to send the page on screen back to its top (`scrollToTop`).
    @State private var toTop = 0
    /// Back is bringing focus up to the bar: it shows even over a scrolled page.
    @State private var revealBar = false

    var body: some View {
        ZStack(alignment: .top) {
            AmbientBackdrop(strength: app.settings.appearance.backgroundIntensity)
            RouteStack()
                #if os(tvOS)
                // The whole screen: the pages' own `gutter` and `pageTop` are the
                // margins (`Metrics.frame(scale:)`), never added to the safe area's.
                .ignoresSafeArea()
                #endif
                .environment(\.scrollToTop, toTop)
                .onPreferenceChange(PageScrolledKey.self) { value in
                    MainActor.assumeIsolated { scrolled = value }
                }
                .modifier(OutOfReachUnderSwitcher())
                #if os(tvOS)
                // A pushed page (a title, a grid, a person, a genre) takes the remote's
                // focus on its first control; a top-level page leaves it to the bar.
                .prefersDefaultFocus(!router.current.isTopLevel, in: scope)
                #endif
            // Kept in place while the quick switch hangs under its avatar.
            FrameTabBar(items: app.navItems, section: router.section, scrolled: scrolled && !router.showsSwitcher && !revealBar,
                        showsExit: showsExit, pushed: !router.current.isTopLevel,
                        go: { router.go($0.route) }, exit: exit, focus: $focus, scope: scope)
                .modifier(OutOfReachUnderSwitcher())
        }
        .modifier(ProfileSwitcherHost(opening: .below))
        // Once focus is in the bar, it stays shown by itself (`focusInside`).
        .onChange(of: focus) { was, now in
            if now != nil { revealBar = false }
            #if os(tvOS)
            // Down from the bar into Settings: the engine lands on whatever row
            // lies under the entry (the gear sits far right, over the rows), and
            // neither `defaultFocus(priority: .userInitiated)` nor a focus scope
            // changed that. Settings moves it to its open section itself.
            if let was, was != "profile", now == nil, case .settings = router.current,
               router.dialog == nil, router.player == nil, !router.showsSwitcher {
                router.enterSettingsFromBar()
            }
            #endif
        }
        #if os(tvOS)
        .focusScope(scope)
        // The intro held the remote's focus: once it is gone, the active tab takes it.
        .onChange(of: introShowing) { was, now in if was && !now { resetFocus(in: scope) } }
        .onExitCommand(perform: backToTop)
        // Back on the avatar once its quick switch closes (the bar is enabled again by then).
        .onChange(of: router.showsSwitcher) { was, now in
            if was && !now { Task { @MainActor in focus = "profile" } }
            // The avatar under the panel is disabled but keeps the focus: the panel takes it.
            if !was && now { Task { @MainActor in resetFocus(in: scope) } }
        }
        #else
        .background { if let backToTop { escape(backToTop) } }
        // The controller's B, likewise (`Shell.tsx`); else the window's Back.
        .onInput { action in
            guard action == .back, let backToTop else { return false }
            backToTop()
            return true
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { FrameScale.shared.update(frame: true, width: $0) }
        .onDisappear { FrameScale.shared.update(frame: false, width: 0) }
        #endif
        #if os(iOS)
        // iPad: the window stays as it is; the status bar and the home indicator go.
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #elseif os(macOS)
        .modifier(HidesIdleCursor())
        #endif
        #if DEBUG
        .task {
            // `-FlickDemoManage`: the quick switch over Settings, then Manage Profiles (captures).
            guard ProcessInfo.processInfo.arguments.contains("-FlickDemoManage") else { return }
            router.go(.settings(section: nil))
            router.openSwitcher()
        }
        #endif
        .environment(\.metrics, .frame(scale: FrameScale.shared.factor))
    }

    /// Back on a top-level page (the `back` effect of `Shell.tsx`): from the
    /// page, focus goes up to the bar and the page back to its top. From the
    /// bar, Back stays put, except on Home where tvOS leaves the app (no
    /// handler: the system's). Anywhere else Back is the router's.
    private var backToTop: (() -> Void)? {
        guard router.current.isTopLevel, router.dialog == nil, router.player == nil else { return nil }
        if focus != nil {
            #if os(tvOS)
            return router.section == "home" ? nil : {}
            #else
            return nil
            #endif
        }
        return {
            // A bar slid away cannot take focus: it shows until focus is in it.
            revealBar = true
            toTop += 1
            #if os(tvOS)
            // `focus = section` is refused here once the page has moved (the
            // card keeps it); the scope's default focus, the active tab on a
            // top-level page, is taken on the next turn.
            Task { @MainActor in resetFocus(in: scope) }
            #else
            focus = router.section
            #endif
        }
    }

    #if !os(tvOS)
    /// Escape, while `backToTop` applies (`BackCommands(frame: true)` leaves it free then).
    private func escape(_ action: @escaping () -> Void) -> some View {
        Button(L("Back"), action: action)
            .keyboardShortcut(.cancelAction)
            .focusable(false)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    #endif
}

/// tvOS: under the quick switch, the bar and the page are out of reach, so
/// the remote stays in the panel; the avatar takes focus back after.
private struct OutOfReachUnderSwitcher: ViewModifier {
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        #if os(tvOS)
        content.disabled(router.showsSwitcher)
        #else
        content
        #endif
    }
}

/// The page on top of `RouteStack` is scrolled past 40 pt (`Shell.tsx`
/// `scrolled`): the Flick Frame bar slides away.
struct PageScrolledKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension EnvironmentValues {
    /// Bumped by `FrameShell`: the page's scroller goes back to its top.
    @Entry var scrollToTop = 0
}
