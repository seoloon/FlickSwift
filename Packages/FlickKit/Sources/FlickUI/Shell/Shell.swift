import SwiftUI
import FlickCore
import FlickCatalog

/// Application frame: ambient backdrop, navigation and the screens. It picks
/// the layout for the device:
/// - macOS, iPad in regular width: floating glass sidebar (desktop);
/// - iPhone, iPad in compact width: glass tab bar at the bottom;
/// - tvOS: Flick Frame, its tab bar floating at the top (`FrameShell`);
/// - macOS and iPad in regular width while `AppModel.frame`: Flick Frame,
///   with *Exit Flick Frame* (an iPad in compact width keeps the iPhone layout).
///
/// The player covers it all (`PlayerLayer`, D9).
struct Shell: View {
    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    #if os(macOS)
    /// The player's controls are hidden (or it is the mini player): the title island goes with them.
    @State private var playerChromeHidden = false
    #endif

    var body: some View {
        Group {
            #if os(tvOS)
            FrameShell()
            #elseif os(macOS)
            if framed { frameShell } else { DesktopShell() }
            #else
            if !wide { PhoneShell() } else if framed { frameShell } else { DesktopShell() }
            #endif
        }
        .modifier(PlayerLayer())
        #if os(macOS)
        // Over the player too; Flick Frame is full screen, without window chrome.
        .overlay(alignment: .topTrailing) { TitleIsland(hidden: framed || playerChromeHidden).ignoresSafeArea() }
        .onPreferenceChange(TitleIslandHiddenKey.self) { value in
            MainActor.assumeIsolated { playerChromeHidden = value }
        }
        #endif
        .modifier(BackCommands(frame: framed))
        .modifier(ToastHost())
        .flickDialogHost()
    }

    #if os(iOS)
    private var wide: Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad }
    #endif

    /// Flick Frame is on screen on macOS or iPad (tvOS reads Back its own way).
    private var framed: Bool {
        #if os(macOS)
        app.frame
        #elseif os(iOS)
        app.frame && wide
        #else
        false
        #endif
    }

    #if !os(tvOS)
    private var frameShell: some View {
        FrameShell(showsExit: true, exit: { Task { await app.toggleFrame() } })
            // FrameShell's metrics are its own: the bars start at the edge here.
            .overlay(alignment: .bottom) { StatusBars().environment(\.metrics, .frame(scale: FrameScale.shared.factor)) }
    }
    #endif
}

// MARK: Player

/// The player over the current page (`router.player`, D9). macOS: an
/// overlay of the window. iPhone, iPad and Apple TV: a full-screen cover,
/// which keeps focus and touches to itself, with its own toasts and dialogs.
/// The screen keeps the playback it opened with until it is gone, so the
/// cover's dismissal still shows the player.
private struct PlayerLayer: ViewModifier {
    @Environment(Router.self) private var router
    @State private var shown: PlayIntent?

    func body(content: Content) -> some View {
        #if os(macOS)
        // The shell under the player is out of reach: Tab and VoiceOver would
        // land on it, and its buttons navigate (closing the player).
        content
            .disabled(router.player != nil)
            .accessibilityHidden(router.player != nil)
            // Under the player the shell gives up its minimum size, so the
            // window can shrink into the mini player (`MiniPlayerWindow`);
            // what overflows is clipped, under the player. Without the
            // player nothing changes: the shell draws under the hidden title
            // bar (`ignoresSafeArea`), which a clip would cut.
            .frame(minWidth: router.player == nil ? nil : 0, maxWidth: router.player == nil ? nil : .infinity,
                   minHeight: router.player == nil ? nil : 0, maxHeight: router.player == nil ? nil : .infinity)
            .clipShape(ClipUnderPlayer(active: router.player != nil))
            .overlay {
            if let intent = router.player {
                PlayerScreen(intent: intent).id(intent)
            }
        }
        #else
        content
            .fullScreenCover(isPresented: Binding(get: { router.player != nil }, set: { if !$0 { router.closePlayer() } })) {
                Group {
                    if let intent = router.player ?? shown {
                        PlayerScreen(intent: intent).id(intent)
                    }
                }
                .modifier(ToastHost())
                .flickDialogHost()
                // The shell stays enabled under the cover: a layer up, the spatial focus
                // cannot reach it (the cover's dialogs go to 2).
                .environment(\.focusLayer, 1)
                .preferredColorScheme(.dark)
            }
            .onChange(of: router.player, initial: true) { _, intent in
                if let intent { shown = intent }
            }
        #endif
    }
}

#if os(macOS)
/// The view's bounds while `active`, else a shape far larger than any
/// window (no clip). One shape either way, so toggling it never rebuilds
/// the shell underneath.
private struct ClipUnderPlayer: Shape {
    var active: Bool
    func path(in rect: CGRect) -> Path {
        Path(active ? rect : rect.insetBy(dx: -100_000, dy: -100_000))
    }
}
#endif

// MARK: Layouts

private struct DesktopShell: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let collapsed = app.sidebarCollapsed
        let base = Metrics.desktop(app.settings.appearance.density)
        var metrics = base
        metrics.contentLeft = collapsed ? base.sidebarCollapsedWidth : base.sidebarWidth
        return ZStack(alignment: .topLeading) {
            AmbientBackdrop(strength: app.settings.appearance.backgroundIntensity)
            // The screen takes its new margin at once while the sidebar,
            // which floats over it, glides; the screen then slides into place
            // by a transform (FLIP), never by re-layout per frame.
            RouteStack()
                .padding(.leading, metrics.contentLeft)
                .animation(nil, value: collapsed)
                .modifier(FlipShift(left: metrics.contentLeft, final: metrics.contentLeft))
            #if os(macOS)
            WindowDragStrip()
            #endif
            #if !os(tvOS)
            StatusBars().frame(maxHeight: .infinity, alignment: .bottom)
            #endif
            Sidebar(items: app.navItems, section: router.section, collapsed: collapsed,
                    go: { router.go($0.route) },
                    toggle: { app.toggleSidebar(reduceMotion: reduceMotion) },
                    enterFrame: { Task { await app.toggleFrame() } })
                #if os(macOS)
                .ignoresSafeArea()
                #endif
        }
        #if os(macOS)
        .ignoresSafeArea(edges: .top)
        #endif
        .modifier(ProfileSwitcherHost(opening: .below))
        .environment(\.metrics, metrics)
    }
}

/// Offsets the content by how far its (already applied) margin still is
/// from where the animation stands: the FLIP of `lib/sidebar.ts`.
private struct FlipShift: ViewModifier, @MainActor Animatable {
    var left: CGFloat
    var final: CGFloat
    var animatableData: CGFloat {
        get { left }
        set { left = newValue }
    }
    func body(content: Content) -> some View { content.offset(x: left - final) }
}

#if os(iOS)
private struct PhoneShell: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        ZStack {
            AmbientBackdrop(strength: app.settings.appearance.backgroundIntensity)
            RouteStack()
                .overlay(alignment: .bottom) { StatusBars() }
                .safeAreaBar(edge: .bottom) {
                    PhoneTabBar(items: NavItems.phone(app.navItems), section: router.section) { router.go($0.route) }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }
        }
        .modifier(ProfileSwitcherHost(opening: .above))
        .environment(\.metrics, .phone)
    }
}
#endif

#if os(macOS)
/// The hidden title bar's band: drags the window like the desktop's strip.
struct WindowDragStrip: View {
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .allowsWindowActivationEvents(true)
            .accessibilityHidden(true)
    }
}
#endif

// MARK: Screens

extension EnvironmentValues {
    /// The page shows (`RouteStack`): one kept alive under the top page has
    /// its endless animations (spinners, skeletons) stopped. Not `isEnabled`:
    /// tvOS's quick switch disables a page still on screen.
    @Entry var onScreen = true
}

/// The history, drawn as a stack: every entry stays alive (scroll position
/// and loaded content survive Back), only the top one shows. A new screen
/// rises 10 pt into place (`enter`), without fading, as on the desktop.
/// iPhone and iPad: a swipe from the left edge drags the top page away and
/// uncovers the one below it (`BackSwipe`).
struct RouteStack: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    /// How far the top page follows the finger (0 at rest).
    @State private var swipe: CGFloat = 0
    @State private var width: CGFloat = 0
    /// The page is leaving: a second swipe waits, so each goes back one page only.
    @State private var settling = false
    /// Resets when the touch ends or is cancelled (no `onEnded` then).
    @GestureState private var dragging = false
    #endif

    private struct Entry: Hashable, Identifiable {
        var index: Int
        var route: Route
        var id: Self { self }
    }

    var body: some View {
        let entries = ([router.root] + router.path).enumerated().map { Entry(index: $0.offset, route: $0.element) }
        let top = entries.count - 1
        ZStack {
            ForEach(entries) { entry in
                let isTop = entry.index == top
                RouteScreen(route: entry.route)
                    .opacity(opacity(entry.index, top: top))
                    #if os(iOS)
                    .offset(x: shift(entry.index, top: top))
                    #endif
                    .animation(nil, value: isTop)
                    .allowsHitTesting(isTop)
                    .disabled(!isTop)
                    .accessibilityHidden(!isTop)
                    // A page kept alive under the top one runs no endless animation.
                    .environment(\.onScreen, opacity(entry.index, top: top) > 0)
                    // Only the page on screen tells Flick Frame it is scrolled.
                    .transformPreference(PageScrolledKey.self) { if !isTop { $0 = false } }
                    .zIndex(Double(entry.index))
                    .transition(.asymmetric(insertion: .offset(y: 10), removal: .identity))
            }
        }
        .animation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion), value: entries)
        #if os(iOS)
        // Simultaneous, on the pages themselves: a tap within the edge band still
        // reaches the control under it, and the sidebar (iPad) is outside RouteStack.
        .simultaneousGesture(backGesture, including: canGoBack ? .all : .subviews)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: dragging) { _, now in
            if !now, !settling, swipe > 0 { settle(back: false) }
        }
        #endif
        // A new profile in use: every screen is built afresh (nothing the
        // previous one loaded survives in a screen's state), unless this
        // window stays on Settings › Profiles (`AppModel.keepsPlace`).
        .id(router.epoch)
        .modifier(ProfileSwitchFade())
    }

    /// Only the top page shows, and the one below it while a swipe uncovers it.
    private func opacity(_ index: Int, top: Int) -> Double {
        if index == top { return 1 }
        #if os(iOS)
        if index == top - 1 { return Double(BackSwipe.progress(translation: swipe, width: width)) }
        #endif
        return 0
    }

    #if os(iOS)
    /// The top page follows the finger; the one below comes from −30 % of the width.
    private func shift(_ index: Int, top: Int) -> CGFloat {
        guard swipe > 0 else { return 0 }
        if index == top { return swipe }
        if index == top - 1 { return -0.3 * width * (1 - BackSwipe.progress(translation: swipe, width: width)) }
        return 0
    }

    /// Not on the root page, under a dialog or under the player.
    private var canGoBack: Bool {
        router.hasAppHistory && router.dialog == nil && router.player == nil
    }

    /// Only a drag starting within 20 pt of the page's left edge, and going right
    /// (drags further in, or vertical ones, are the page's own scrolls).
    private var backGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { drag in
                guard !settling, BackSwipe.starts(at: drag.startLocation.x, canGoBack: canGoBack),
                      BackSwipe.isHorizontal(drag.translation) else { return }
                swipe = max(0, drag.translation.width)
            }
            .onEnded { drag in
                guard !settling, BackSwipe.starts(at: drag.startLocation.x, canGoBack: canGoBack) else { return }
                settle(back: BackSwipe.isHorizontal(drag.translation)
                    && BackSwipe.commits(translation: drag.translation.width, velocity: drag.velocity.width, width: width))
            }
    }

    /// Back: the page slides out, then the stack drops it; otherwise it slides back, the stack untouched.
    private func settle(back: Bool) {
        let animation = Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion)
        guard back else {
            withAnimation(animation) { swipe = 0 }
            return
        }
        let leaving = router.current
        let finish = {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                // A tap elsewhere may have navigated meanwhile: then nothing is dropped.
                if router.current == leaving { router.back() }
                swipe = 0
            }
            settling = false
        }
        guard let animation else { return finish() }
        settling = true
        withAnimation(animation) { swipe = width } completion: { finish() }
    }
    #endif
}

/// One route's screen.
private struct RouteScreen: View {
    var route: Route

    var body: some View {
        switch route {
        case .home:
            HomeRoute()
        case .libraries(let kind): LibrariesRoute(kind: kind)
        case .library(let id): LibraryByID(id: id)
        case .item(let id, _): DetailRoute(id: id).id(id)
        case .favorites: FavoritesRoute()
        case .watch: WatchView()
        case .person(let id, let name, let from): PersonRoute(id: id, name: name, from: from).id(id)
        case .search: SearchRoute()
        case .admin: AdminRoute()
        case .debug: DebugView()
        case .genre(let kind, let name): GenreRoute(kind: kind, genre: name)
        case .settings(let section, let personal, let tab):
            SettingsView(section: section, personal: personal, tab: tab)
        }
    }
}

/// Home over the real catalogue; in debug builds `-FlickDemo` shows a
/// sample instead (`-FlickDemoComponents` the component gallery).
private struct HomeRoute: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-FlickDemoPin") {
            ProfilesDemoScreen()
        } else if args.contains("-FlickDemoComponents") || args.contains("-FlickDemoDialog") {
            DemoHome()
        } else if args.contains("-FlickDemo") {
            HomeDemoScreen()
        } else {
            HomeView(model: HomeModel(catalog: app.catalog))
        }
        #else
        HomeView(model: HomeModel(catalog: app.catalog))
        #endif
    }
}

/// A title's page over the real catalogue; in debug builds a title of the
/// `-FlickDemo` sample shows the sample.
private struct DetailRoute: View {
    var id: ItemRef
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo"), id.server == HomeDemo.server {
            DetailDemoScreen(id: id)
        } else {
            DetailView(model: model)
        }
        #else
        DetailView(model: model)
        #endif
    }

    private var model: DetailModel {
        // A toggle answered once another profile is in use is dropped.
        let epoch = app.profileEpoch
        return DetailModel(id: id, catalog: app.catalog,
                    servers: { app.servers.filter { $0.connected && !$0.server.disabled }.map(\.server) },
                    overlay: { app.overridden($0) },
                    commit: { app.commit($1, of: $0, epoch: epoch) })
    }
}

/// Favourites over the real catalogue; in debug builds `-FlickDemo` shows a sample.
private struct FavoritesRoute: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo") {
            FavoritesDemoScreen(empty: ProcessInfo.processInfo.arguments.contains("-FlickDemoFavoritesEmpty"))
        } else {
            FavoritesView(model: FavoritesModel(catalog: app.catalog))
        }
        #else
        FavoritesView(model: FavoritesModel(catalog: app.catalog))
        #endif
    }
}

/// Server management over the real catalogue.
private struct AdminRoute: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if AdminDemo.isOn {
            AdminView(model: AdminModel(admin: { _ in AdminDemo.Provider() }, toast: { app.show($0) }))
        } else {
            AdminView(model: AdminModel(admin: { try? await app.catalog.provider($0) as? any AdminProvider }, toast: { app.show($0) }))
        }
        #else
        AdminView(model: AdminModel(admin: { try? await app.catalog.provider($0) as? any AdminProvider }, toast: { app.show($0) }))
        #endif
    }
}

/// A person's page over the people service; in debug builds a person of the
/// `-FlickDemo` sample shows the sample.
private struct PersonRoute: View {
    var id: ItemRef
    var name: String
    var from: ItemRef?
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo"), id.server == HomeDemo.server {
            PersonDemoScreen(id: id, name: name, from: from)
        } else {
            PersonView(model: model)
        }
        #else
        PersonView(model: model)
        #endif
    }

    private var model: PersonModel { PersonModel(person: id, name: name, from: from, source: .live(app.people)) }
}

/// Search over the real catalogue; in debug builds `-FlickDemo` shows a sample.
private struct SearchRoute: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo") {
            SearchDemoScreen(term: SearchDemo.demoTerm(ProcessInfo.processInfo.arguments))
        } else {
            SearchView(model: SearchModel(catalog: app.catalog))
        }
        #else
        SearchView(model: SearchModel(catalog: app.catalog))
        #endif
    }
}

/// One genre's titles over the real catalogue; `-FlickDemo` shows a sample.
private struct GenreRoute: View {
    var kind: ItemKind
    var genre: String
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo") {
            GenreDemoScreen(kind: kind, genre: genre)
        } else {
            GenreGridView(kind: kind, genre: genre, model: GenreGridModel(kind: kind, genre: genre, catalog: app.catalog))
        }
        #else
        GenreGridView(kind: kind, genre: genre, model: GenreGridModel(kind: kind, genre: genre, catalog: app.catalog))
        #endif
    }
}

/// Libraries over the real catalogue; in debug builds `-FlickDemo` shows a sample.
private struct LibrariesRoute: View {
    var kind: LibraryKind?

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-FlickDemo") {
            LibraryDemoScreen(kind: kind)
        } else {
            LibrariesView(kind: kind)
        }
        #else
        LibrariesView(kind: kind)
        #endif
    }
}

/// A library opened from its tile: its name and kind come from the known
/// libraries, or from the servers when they are not loaded yet (restore,
/// deep link). The kind is never guessed.
private struct LibraryByID: View {
    var id: ItemRef
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.metrics) private var metrics
    @State private var resolved: Library?
    @State private var outcome: LibraryResolver.Outcome?
    @State private var attempt = 0

    private var demo: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-FlickDemo")
        #else
        false
        #endif
    }

    /// The libraries to look the id up in (the sample ones only exist in debug builds).
    private var candidates: [ServerLibraries] {
        #if DEBUG
        demo ? LibraryDemo.libraries : app.libraries
        #else
        app.libraries
        #endif
    }

    var body: some View {
        Group {
            if let library = resolved ?? LibraryResolver.find(id, in: candidates) {
                LibraryRoute(library: library, demo: demo).id(id)
            } else if case .missing = outcome {
                ScreenScroll {
                    VStack(alignment: .leading, spacing: 32) {
                        BackButton()
                        EmptyState(L("Library not found"), message: { Text(L("No connected server has this library. It may have been removed, or its server is offline.")) })
                    }
                    .padding(.top, metrics.pageTop).padding(.leading, metrics.gutter)
                }
            } else if case .unreachable(let why) = outcome {
                ScreenScroll {
                    VStack(alignment: .leading, spacing: 32) {
                        BackButton()
                        EmptyState(L("Could not load this library"), message: { Text(why) },
                                   actions: { FlickButton(L("Try again"), icon: "arrow.clockwise", variant: .primary) { attempt += 1 } })
                    }
                    .padding(.top, metrics.pageTop).padding(.leading, metrics.gutter)
                }
            } else {
                ScreenScroll { CenteredSpinner().padding(.top, metrics.pageTop) }
            }
        }
        .task(id: "\(id.server)-\(id.key)-\(attempt)-\(app.ready)") {
            guard !demo, app.ready, resolved == nil, LibraryResolver.find(id, in: app.libraries) == nil else { return }
            outcome = nil
            let result = await LibraryResolver.resolve(id, known: app.libraries, catalog: app.catalog)
            guard !Task.isCancelled else { return }
            if case .found(let library) = result { resolved = library }
            outcome = result
        }
    }
}

// MARK: Back and toasts

/// Back from the keyboard (Escape; ⌘[ is Go › Back) and the Siri Remote (Menu). On tvOS
/// Menu at the top level is left to the system, which leaves the app.
/// While the player is open, it reads Back itself (`PlayerScreen`).
private struct BackCommands: ViewModifier {
    /// Flick Frame is on screen (macOS, iPad: task 5 passes it).
    var frame = false
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        #if os(tvOS)
        content.onExitCommand(perform: router.hasAppHistory || router.dialog != nil || router.player != nil ? { router.back() } : nil)
        #else
        // In Flick Frame, the top level without a dialog leaves Escape to
        // `FrameShell.backToTop` (Back has nothing to do there).
        content.background {
            if router.player == nil && (!frame || router.hasAppHistory || router.dialog != nil) { keys }
        }
        #endif
    }

    #if !os(tvOS)
    private var keys: some View {
        Group {
            // ⌘[ is Go › Back (`FlickCommands`).
            Button(L("Back")) { router.back() }.keyboardShortcut(.cancelAction)
        }
        .focusable(false)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    #endif
}

/// The app's short messages, on glass at the bottom.
struct ToastHost: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack {
                if let toast = app.toast {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.message)
                            .font(.flick(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                        if let detail = toast.detail {
                            Text(detail).font(.flick(size: 13)).foregroundStyle(Theme.mutedForeground)
                        }
                    }
                    .padding(.horizontal, 20.ui)
                    .padding(.vertical, 12.ui)
                    // A capsule; a rounded card under two lines.
                    .flickGlass(.strong, in: RoundedRectangle(cornerRadius: toast.detail == nil ? 999 : 20.ui, style: .continuous))
                    .padding(.bottom, 96.ui)
                    .padding(.horizontal, 16.ui)
                    .id(toast.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .animation(Motion.panel, value: app.toast)
        }
    }
}

// MARK: Demo (debug builds, `-FlickDemo`)

#if DEBUG
/// Sample content to look at the components in a running app before the
/// real screens exist.
private struct DemoHome: View {
    @Environment(\.metrics) private var metrics
    @State private var dialog = ProcessInfo.processInfo.arguments.contains("-FlickDemoDialog")
    @State private var blur = true
    @State private var strength = 0.6
    @State private var density = "comfortable"

    private static let server = ServerID()
    private static func item(_ i: Int, _ title: String, kind: ItemKind = .movie, played: Bool = false, position: Int = 0) -> MediaItem {
        MediaItem(id: ItemRef(server: server, key: "\(i)"), kind: kind, title: title, year: 2000 + i, runtimeMs: 7_200_000,
                  officialRating: "PG-13", genres: ["Drama", "Science Fiction"], user: UserState(played: played, positionMs: position),
                  episode: kind == .episode ? EpisodeInfo(seriesTitle: "Severance", seasonNumber: 2, episodeNumber: i % 100) : nil)
    }
    private static let posters = ["Arrival", "Dune", "Her", "Moon", "Sicario", "Prisoners", "Enemy", "Annihilation", "Ex Machina", "Gravity"]
        .enumerated().map { item($0.offset, $0.element, played: $0.offset == 2) }
    private static let episodes = (1...6).map { item(100 + $0, "Episode \($0)", kind: .episode, position: $0 * 600_000) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    HeroBackdrop(image: nil)
                    VStack(alignment: .leading, spacing: 16) {
                        TitleArt(item: Self.posters[1])
                        MetaLine(item: Self.posters[1]) { Pill("4K", tone: .strong) }
                        HStack(spacing: 12) {
                            FlickButton("Play", icon: "play", iconFilled: true, variant: .primary, size: .lg) {}
                            FlickButton("Open dialog", icon: "rectangle.on.rectangle") { dialog = true }
                        }
                    }
                    .padding(.horizontal, metrics.gutter)
                    .padding(.bottom, 32)
                }
                .frame(height: 520)
                Shelf(title: "Continue Watching", items: Self.episodes, shape: .thumb)
                Shelf(title: "Recently Added", items: Self.posters, shape: .poster, index: 1)
                SettingsGroup("Appearance") {
                    ToggleRow("Frosted glass", hint: "Turn off on slow graphics.", isOn: $blur)
                    SelectRow("Density", selection: $density, options: [Choice("comfortable", "Comfortable"), Choice("compact", "Compact")])
                    SliderRow("Artwork colour in background", value: $strength, in: 0...1, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }
                    LinkRow("Servers", value: "1") {}
                    InfoRow("Version", value: "0.1.0")
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, metrics.gutter)
                .padding(.bottom, 96)
            }
        }
        .flickDialog(isPresented: $dialog, title: "Add a Jellyfin server",
                     description: "Enter the address you use to reach it in a browser.") {
            FlickTextField("Server address", text: .constant("watch.example.com"))
            HStack { Spacer(); FlickButton("Continue", variant: .primary) { dialog = false } }
        }
    }
}
#endif
