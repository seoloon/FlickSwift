import SwiftUI
import FlickCore
import FlickCatalog
import FlickServer

/// A title's page: the artwork fills the top with the actions on it, then
/// seasons or children, cast, similar titles and the file's technical
/// details. Port of `Detail` in `Detail.tsx`.
///
/// Play / Resume open the player over the page (`Router.play`), as the
/// *Resume* setting has them (D11); the page reads the title again once the
/// player is left (`Reload`).
struct DetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AmbientState.self) private var ambient
    @Environment(\.metrics) private var metrics
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @State private var model: DetailModel
    @State private var shown = false
    @State private var attempt = 0
    /// The status bar / title bar height the page draws under: the back button and the title clear it.
    @State private var topInset: CGFloat = 0

    init(model: DetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let item = model.item {
                    page(item)
                } else if let error = model.loadError {
                    ScreenScroll {
                        EmptyState(L("Not available"), message: { Text(error) },
                                   actions: { FlickButton(L("Try again"), icon: "arrow.clockwise", variant: .primary) { attempt += 1 } })
                            .padding(.top, metrics.pageTop + 56)
                    }
                } else {
                    ScreenScroll { CenteredSpinner().padding(.top, metrics.pageTop) }
                }
            }
            #if os(tvOS)
            // The tvOS page carries its own, which scrolls away with the title (`DetailTV`).
            if model.item == nil {
                BackButton()
                    .padding(.top, metrics.pageTop)
                    .padding(.leading, metrics.gutter)
            }
            #else
            BackButton()
                .padding(.top, metrics.pageTop)
                .padding(.leading, metrics.gutter)
            #endif
        }
        #if os(iOS)
        .refreshable { await model.refresh() }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        // Again after Try again, and whenever the app changed what the
        // server holds for the person (a toggle, a playback left): the page
        // stays alive under the player and shows the progress made (P4).
        .task(id: Reload(attempt: attempt, generation: app.homeGeneration)) { await model.load() }
        .onChange(of: model.item, initial: true) { _, item in ambient.show(item) }
    }

    @ViewBuilder private func page(_ item: MediaItem) -> some View {
        #if os(tvOS)
        DetailTV(model: model)
        #elseif os(iOS)
        if portraitPhone { DetailPhone(model: model) } else { wide(item) }
        #else
        wide(item)
        #endif
    }

    #if os(iOS)
    /// An iPhone held upright (or an iPad's narrowest split): the page as one column (`DetailPhone`).
    /// Not `metrics.gutter`: the phone layout has 20 pt in landscape and in a compact iPad split too.
    private var portraitPhone: Bool { horizontalSizeClass == .compact && verticalSizeClass == .regular }
    #endif

    #if !os(tvOS)
    /// The page on its artwork, the actions over it (macOS, iPad, iPhone in landscape).
    private func wide(_ item: MediaItem) -> some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                hero(item)
                VStack(alignment: .leading, spacing: 16) {
                    if item.kind == .series { EpisodeList(model: model) }
                    if item.kind == .season || item.kind == .collection || item.kind == .playlist { Self.childrenShelf(item, model: model) }
                    if !item.credits.isEmpty { CastRow(credits: Array(item.credits.prefix(30)), from: item.id) }
                    if !model.similar.isEmpty { Shelf(title: L("More Like This"), items: model.similar, shape: .poster, index: 2) }
                    if !item.sources.isEmpty { MediaInfo(sources: item.sources) }
                }
                .padding(.bottom, 96)
            }
        }
        .contentBleedsUnderTop()
    }
    #endif

    // MARK: Hero

    private func hero(_ item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            // The hero is at least 80 % of the screen: the shelves start below the fold.
            Color.clear
                .containerRelativeFrame(.vertical) { screen, _ in max(metrics.heroMinHeight + 32, screen * (metrics.heroFraction + 0.06)) }
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 20) {
                DetailHeading(item: item, model: model)
                    .opacity(shown ? 1 : 0)
                if let notice = model.notice { Notice(tone: .error) { Text(notice) } }
                DetailActions(item: item, model: model)
                if let overview = item.overview, !overview.isEmpty {
                    ClampedText(overview, lines: 4)
                        .font(.flick(size: 17)).lineSpacing(5)
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: 672.ui, alignment: .leading)
                        .opacity(shown ? 1 : 0)
                }
            }
            .frame(maxWidth: 768.ui, alignment: .leading)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, topInset + metrics.pageTop + 72)
            .padding(.bottom, 56)
            // The block rises; only its text fades (glass must not sit under a fading ancestor).
            .offset(y: shown ? 0 : 20)
        }
        // The whole width: up from any card below, or down from any tab, reaches the actions.
        .tvFocusSection()
        .background(alignment: .top) { HeroBackdrop(image: item.images.backdrop ?? item.images.thumb).ignoresSafeArea(edges: [.top, .horizontal]) }
        .task {
            withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) { shown = true }
        }
    }

    // MARK: Children

    /// A season's episodes, a collection's or a playlist's titles (`DetailTV` too).
    @ViewBuilder static func childrenShelf(_ item: MediaItem, model: DetailModel) -> some View {
        if let children = model.children {
            let season = item.kind == .season
            if !children.isEmpty { Shelf(title: season ? L("Episodes") : L("Titles"), items: children, shape: season ? .thumb : .poster) }
        } else {
            CenteredSpinner()
        }
    }
}

// MARK: - Heading and actions (shared with `DetailTV`)

/// The title (or its logo), the tagline, the facts and the servers that have it.
struct DetailHeading: View {
    var item: MediaItem
    var model: DetailModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            TitleArt(item: item)
            if let tagline = item.tagline, !tagline.isEmpty {
                Text(tagline).font(.flick(size: 18, weight: .medium)).italic().foregroundStyle(.white.opacity(0.85))
            }
            MetaLine(item: item) {
                if let rating = item.communityRating {
                    Text(verbatim: "★ \(rating.formatted(.number.precision(.fractionLength(1))))").foregroundStyle(.white.opacity(0.8))
                }
                ForEach(Format.badges(item.sources.first), id: \.self) { Pill($0) }
            }
            sourcesRow
        }
    }

    /// Where the title is, and the other servers that have it.
    @ViewBuilder private var sourcesRow: some View {
        if model.id.isLocal {
            LocalBadge(fontSize: 14)
        } else if let first = model.sources.first {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                ServerBadge(server: first, fontSize: 14)
                let others = model.alsoOn
                if !others.isEmpty {
                    Text(verbatim: "·").foregroundStyle(.white.opacity(0.35)).accessibilityHidden(true)
                    Text(L("Also on")).font(.flick(size: 14)).foregroundStyle(.white.opacity(0.5))
                    ForEach(others, id: \.id) { ServerBadge(server: $0, quiet: true, fontSize: 14) }
                }
            }
        }
    }
}

/// Play / Resume (and Start Over), Watch Together, the download (not on
/// tvOS), watched and favourite.
struct DetailActions: View {
    var item: MediaItem
    var model: DetailModel
    /// iPhone in portrait (`DetailPhone`): Play across the width, round buttons under it.
    var phone = false
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    /// Play took the remote's focus when the page opened: a Play that comes
    /// later (Mark as watched turns Resume into Play) leaves it where it is.
    @State private var playTookFocus = false

    var body: some View {
        #if os(iOS)
        if phone { phoneLayout } else { flow }
        #else
        flow
        #endif
    }

    private var flow: some View {
        FlowLayout(spacing: 12, lineSpacing: 12) {
            // By place: Play turning into Resume after the player keeps the button, and the focus it holds.
            ForEach(Array(DetailView.playButtons(item: item, resume: app.settings.playback.resume).enumerated()), id: \.offset) { _, button in
                switch button.role {
                case .play, .resume:
                    FlickButton(button.label, icon: "play", iconFilled: true, variant: .primary, size: .lg) { start(button) }
                        // The page opens on Play with the remote, not on the tab bar,
                        // and Play takes it back when the player closes (`remembersRemoteFocus`).
                        .takesRemoteFocusOnAppear(!playTookFocus)
                        .onAppear { playTookFocus = true }
                case .startOver:
                    FlickButton(button.label, icon: "arrow.counterclockwise", size: .lg, label: L("Start over")) { start(button) }
                }
            }
            watchButton
            downloadButton
            watchedButton
            favouriteButton
        }
    }

    #if os(iOS)
    private var phoneLayout: some View {
        let buttons = DetailView.playButtons(item: item, resume: app.settings.playback.resume)
        return VStack(alignment: .leading, spacing: 16) {
            if let main = buttons.first(where: { $0.role != .startOver }) {
                FlickButton(main.label, icon: "play", iconFilled: true, variant: .primary, size: .lg) { start(main) }
                    .stretched()
            }
            FlowLayout(spacing: 12, lineSpacing: 12) {
                if let startOver = buttons.first(where: { $0.role == .startOver }) {
                    FlickButton(icon: "arrow.counterclockwise", size: .iconLarge, label: L("Start over")) { start(startOver) }
                }
                watchButton
                downloadButton
                watchedButton
                favouriteButton
            }
        }
    }
    #endif

    private var watchedButton: some View {
        FlickButton(icon: item.user.played ? "checkmark.circle" : "checkmark", iconFilled: item.user.played, size: .iconLarge,
                    label: item.user.played ? L("Mark as unwatched") : L("Mark as watched")) {
            Task { await model.togglePlayed(); if model.notice == nil { Haptic.success() } }
        }
    }

    private var favouriteButton: some View {
        FlickButton(icon: "heart", iconFilled: item.user.favorite, size: .iconLarge,
                    label: item.user.favorite ? L("Remove from favourites") : L("Add to favourites")) {
            Task { await model.toggleFavorite(); if model.notice == nil { Haptic.success() } }
        }
    }

    // MARK: Watch together and downloads

    /// In a room only the host picks the title: a guest is told instead of getting an error screen.
    private func start(_ button: DetailView.PlayButton) {
        if DetailView.guestMustWait(room: app.watch.room) {
            app.show(L("Only the host can choose what the room watches."))
        } else {
            DetailView.press(button, router: router)
        }
    }

    private var watchButton: some View {
        DetailWatchButton(item: item, phone: phone)
    }

    @ViewBuilder private var downloadButton: some View {
        #if !os(tvOS)
        DetailDownloadButton(item: item)
        #endif
    }
}

/// "Watch Together" (to the Watch screen) or, in a room as its host, "Watch in Room".
/// tvOS: a round icon beside watched and favourite. A view of its own: only
/// it follows the room, not the whole row of actions.
private struct DetailWatchButton: View {
    var item: MediaItem
    var phone: Bool
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        switch DetailView.watchButton(item: item, room: app.watch.room, available: app.watch.status.available) {
        case .together:
            #if os(tvOS)
            FlickButton(icon: "person.2", size: .iconLarge, label: L("Watch Together")) { router.go(.watch) }
            #else
            FlickButton(phone ? nil : L("Watch Together"), icon: "person.2", size: phone ? .iconLarge : .lg,
                        label: L("Watch Together")) { router.go(.watch) }
            #endif
        case .inRoom:
            #if os(tvOS)
            FlickButton(icon: "person.2", size: .iconLarge, label: L("Watch in Room")) { watchInRoom() }
            #else
            FlickButton(phone ? nil : L("Watch in Room"), icon: "person.2", size: phone ? .iconLarge : .lg,
                        label: L("Watch in Room")) { watchInRoom() }
            #endif
        case nil:
            EmptyView()
        }
    }

    private func watchInRoom() {
        Task {
            do throws(FlickError) { try await app.watch.selectMedia(item.id) } catch { app.show(error.message) }
        }
    }
}

#if !os(tvOS)
/// The Download button (not on tvOS): an icon, its progress while it downloads, and a way to the
/// downloads once it is done. A view of its own: only it redraws with the downloads' progress.
private struct DetailDownloadButton: View {
    var item: MediaItem
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        let service = app.downloads
        switch DetailView.downloadButton(item: item, configured: service?.configured ?? false, forbidden: service?.forbidden ?? false,
                                         download: service?.download(of: item.id)) {
        case .hidden:
            EmptyView()
        case .idle:
            FlickButton(icon: "arrow.down.circle", size: .iconLarge, label: L("Download")) { enqueue() }
        case .progress(let text):
            FlickButton(text, icon: "arrow.down.circle", size: .lg, label: L("Downloads")) { router.go(DetailView.downloadsSettings) }
        case .done:
            FlickButton(icon: "arrow.down.to.line", size: .iconLarge, label: L("Downloaded: open in Flick Server settings")) {
                router.go(DetailView.downloadsSettings)
            }
        }
    }

    private func enqueue() {
        guard let service = app.downloads else { return }
        Task {
            do throws(FlickError) {
                let queued = try await service.enqueue(item.id)
                Haptic.success()
                app.show(queued.count > 1 ? L("\(queued.count) episodes added to downloads") : L("Added to downloads"))
            } catch {
                app.show(error.message)
            }
        }
    }
}
#endif

// MARK: - Play / Resume (D11)

extension DetailView {
    /// A play button of the page: what it says and the playback it opens.
    struct PlayButton: Hashable, Sendable {
        enum Role: Hashable, Sendable { case play, resume, startOver }
        var role: Role
        var label: String
        var intent: PlayIntent
    }

    /// What the page's task depends on: Try again, and `homeGeneration`.
    struct Reload: Hashable, Sendable {
        var attempt: Int
        var generation: Int
    }

    /// The page's play buttons for `item` under the *Resume* setting (D11),
    /// with the desktop's labels (`Detail.tsx`): "Resume · <time left>" from
    /// the resume point, "Start Over" from 0, "Play" from 0.
    /// - *Ask*: Resume and Start Over;
    /// - *Always resume*: Resume only;
    /// - *Always start over*: Play from 0 (Resume stays in the item menu).
    ///
    /// A title that was not started (or was watched: its resume point is
    /// cleared) has Play only; a series, a season or a collection none.
    /// Every start looks for prerolls (the player only plays them from 0).
    static func playButtons(item: MediaItem, resume: ResumeBehavior) -> [PlayButton] {
        guard item.kind.isPlayable else { return [] }
        let fromStart = PlayIntent(item: item.id, startMs: 0, lookForPrerolls: true)
        guard item.user.positionMs > 0, resume != .startOver else { return [PlayButton(role: .play, label: L("Play"), intent: fromStart)] }
        let resuming = PlayButton(role: .resume, label: resumeLabel(item),
                                  intent: PlayIntent(item: item.id, startMs: item.user.positionMs, lookForPrerolls: true))
        guard resume == .ask else { return [resuming] }
        return [resuming, PlayButton(role: .startOver, label: L("Start Over"), intent: fromStart)]
    }

    /// "Resume · 1 h 20 left"; "Resume" under a minute left.
    static func resumeLabel(_ item: MediaItem) -> String {
        let left = Format.remaining(item)
        return left.isEmpty ? L("Resume") : L("Resume · \(left)")
    }

    /// Settings › Flick Server › Downloads.
    static let downloadsSettings = Route.settings(section: "flickserver", tab: "downloads")

    /// A guest cannot choose what a room watches.
    static func guestMustWait(room: RoomState?) -> Bool {
        room.map { !$0.isHost } ?? false
    }

    enum WatchButton: Equatable, Sendable { case together, inRoom }

    /// Movies and episodes only: "Watch in Room" for the host of a room, "Watch Together" outside one
    /// while Watch Together is available. Never for a download: it is on this device only.
    static func watchButton(item: MediaItem, room: RoomState?, available: Bool) -> WatchButton? {
        guard item.kind == .movie || item.kind == .episode, !item.id.isLocal else { return nil }
        if let room { return room.isHost ? .inRoom : nil }
        return available ? .together : nil
    }

    /// Opens the player over the page (`playPath`).
    static func press(_ button: PlayButton, router: Router) {
        router.play(button.intent)
    }
}

/// "Media Info": what the server reports about each version of the file.
/// Port of `TechInfo` in `Detail.tsx`.
struct MediaInfo: View {
    var sources: [MediaSource]
    @Environment(\.metrics) private var metrics
    @State private var index = 0

    private var source: MediaSource { sources[min(index, sources.count - 1)] }

    var body: some View {
        Panel(L("Media Info"), actions: {
            if sources.count > 1 {
                Segmented(sources.enumerated().map { Choice($0.offset, $0.element.name ?? L("Version \($0.offset + 1)")) },
                          selection: $index, size: .sm, label: L("Versions"))
            }
        }, content: {
            Facts(rows: Self.rows(source))
            Text(L("Reported by the server. The player verifies the real stream when playback starts."))
                .font(.flick(size: 12)).foregroundStyle(Theme.mutedForeground)
        })
        .frame(maxWidth: 896.ui, alignment: .leading)
        .padding(.horizontal, metrics.gutter)
        .padding(.top, 16)
    }

    static func rows(_ s: MediaSource) -> [(String, String)] {
        var rows: [(String, String)] = [(L("File"), "\(s.container?.uppercased() ?? "") \(Format.bitrate(bps: s.bitrate))".trimmingCharacters(in: .whitespaces))]
        for v in s.video {
            var range = ""
            if case .unknown = v.range {} else { range = v.range.label }
            let fps = v.frameRate.map { "\($0.formatted(.number.precision(.fractionLength(0...3)))) fps" } ?? ""
            rows.append((L("Video"), [Format.resolution(width: v.width, height: v.height), Format.videoCodec(v.codec),
                                   v.bitDepth.map { "\($0)-bit" } ?? "", range, fps].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        for a in s.audio {
            let spatial = a.spatial.map { $0 == .dolbyAtmos ? "Atmos" : "DTS:X" } ?? ""
            rows.append((L("Audio"), [a.language ?? L("Unknown"), Format.audioCodec(a.codec), Format.channels(a.channels), spatial, a.title ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        for t in s.subtitles {
            rows.append((L("Subtitles"), [t.language ?? L("Unknown"), t.format.rawValue.uppercased(), t.forced ? L("forced") : "",
                                       t.hearingImpaired ? "SDH" : "", t.external ? L("external") : ""].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        return rows
    }
}

#if !os(tvOS)
extension DetailView {
    /// What the Download button shows.
    enum DownloadButton: Equatable, Sendable {
        case hidden
        /// Nothing downloaded: the icon.
        case idle
        /// Downloading or paused: its text.
        case progress(String)
        /// On this device: opens the downloads.
        case done
    }

    /// Hidden without a Flick Server link, for an account refused downloads (403), for a title that
    /// already is a download, and for anything but a movie, an episode, a season or a series.
    static func downloadButton(item: MediaItem, configured: Bool, forbidden: Bool, download: DownloadItem?) -> DownloadButton {
        guard configured, !forbidden, !item.id.isLocal, [.movie, .episode, .season, .series].contains(item.kind) else { return .hidden }
        guard let download else { return .idle }
        if download.state == .done { return download.missing ? .idle : .done }
        let share = "\(DownloadFormat.percent(download)) %"
        return .progress(download.state == .paused ? L("Paused") : L("Downloading · \(share)"))
    }
}
#endif
