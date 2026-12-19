import Foundation
import Observation
import Synchronization
import FlickCore
import FlickNet
import FlickCatalog
import FlickPlayback
import FlickPlayer

extension PlaybackFlow {
    /// The Skip button's text for a marker.
    static func skipLabel(_ kind: MarkerKind) -> String {
        switch kind {
        case .recap: L("Skip Recap")
        case .credits: L("Skip Credits")
        default: L("Skip Intro")
        }
    }
}

// MARK: - Player

/// What the player screen shows and does around the picture. Port of the
/// logic of `DESK/ui/src/features/player/PlayerView.tsx`: the controls'
/// timer, Skip Intro / Recap / Credits, Up Next and its countdown, prerolls,
/// the end of a title, previous / next, quality changes. The screens of
/// tasks 14–16 draw it.
///
/// It plays through the app's one `PlayerSession` (D8) and follows its
/// snapshot. Every start it asks for carries its own `PlaybackOwner`: on
/// macOS a playback started in another window (the same title included)
/// takes the session over, and this model then neither reacts to that title
/// nor stops it when it closes. Switching to
/// another item (next episode, prerolls) happens in place, so the window
/// (fullscreen, Picture in Picture) stays as it is (the desktop's `handoff`).
/// Every wait runs on the injected clock.
@MainActor @Observable
final class PlayerModel {
    private(set) var intent: PlayIntent
    /// The controls, as the timer leaves them (see `chromeVisible`).
    private(set) var chrome = true
    var menuOpen = false {
        didSet {
            // A menu opens on its root page (the desktop remounts it); on
            // close the page stays, so the card fades out as it is.
            if !oldValue && menuOpen { menuPage = .root; roomPanel = nil }
            if oldValue && !menuOpen { poke() }
        }
    }
    /// The player menu's page; Back or Left on another page returns to the root.
    var menuPage: PlayerMenu.Page = .root
    /// The bar's Audio and Subtitles buttons: straight to their page, in the
    /// menu or (tvOS) the info panel. The same button again closes it.
    func toggleTracks(_ page: PlayerMenu.Page) {
        #if os(tvOS)
        infoPanelOpen = true
        menuPage = page
        #else
        if menuOpen && menuPage == page {
            menuOpen = false
        } else {
            episodesOpen = false
            menuOpen = true
            menuPage = page
        }
        #endif
    }
    var episodesOpen = false {
        didSet {
            if episodesOpen { roomPanel = nil }
            if oldValue && !episodesOpen { poke() }
        }
    }
    /// The room card the Watch room / Chat buttons open (`RoomPanel`); opening it closes the menu and the episodes.
    var roomPanel: RoomPanel.Tab? {
        didSet {
            if roomPanel != nil { menuOpen = false; episodesOpen = false; infoPanelOpen = false }
            if oldValue != nil && roomPanel == nil { poke() }
        }
    }
    /// tvOS: the info panel at the top (`PlayerInfoPanelTV`), in place of the
    /// menu. It opens with the Playback tab's list (`menuPage` at the root).
    var infoPanelOpen = false {
        didSet {
            if !oldValue && infoPanelOpen { menuPage = .root; roomPanel = nil; episodesOpen = false }
            if oldValue && !infoPanelOpen { poke() }
        }
    }
    /// The position under the finger while the timeline is dragged.
    var scrubMs: Int?
    /// tvOS: a swipe on the remote's surface moves a preview playhead (`Scrub`);
    /// select seeks there, Back drops it. Never set elsewhere.
    private(set) var scrub: Scrub?
    /// Seconds before the next episode starts by itself; `nil` without a countdown.
    private(set) var countdown: Int?
    /// View Credits closed the Up Next card.
    private(set) var nextDismissed = false
    /// The Skip button was up for 12 s: it now only shows with the controls.
    private(set) var skipExpired = false
    private(set) var markers: [Marker] = []
    private(set) var adjacent: Adjacent?
    private(set) var item: MediaItem?
    /// "Playback stopped": why the title cannot play.
    private(set) var error: String?
    private(set) var phase: Phase = .loading { didSet { refreshAwake() } }
    /// The first frame played: the artwork placeholder goes.
    private(set) var started = false
    /// The interpolated position, for the timeline (`shownPositionMs`).
    /// Changes with every engine report: only `TimelineView` closures read it.
    private(set) var timeline = PlaybackClock()
    /// `timeline.durationMs`, written only when it changes: views read this
    /// one, so they do not follow every report.
    private(set) var durationMs: Int?
    /// The position the flow works on, in whole seconds (the desktop's `useSecond`).
    private(set) var positionMs = 0
    /// Bumped by every seek, and by a jump the engine reports (a room's seek):
    /// the playhead glides to it while playing (`PlayerBottomBar`).
    private(set) var seeks = 0
    /// The player was left; the screen closes.
    private(set) var closed = false { didSet { refreshAwake() } }
    /// Another window took the session over (D8): this title was stopped
    /// there, and nothing here acts on the session any more.
    private(set) var displaced = false { didSet { refreshAwake() } }
    /// The display the window is on, for the decision.
    var displayID: String?
    /// The window is full screen for this playback (macOS: `PlayerFullscreen`
    /// follows it both ways). Elsewhere the player is always full screen
    /// (D13). Kept from one episode to the next (the desktop's `handoff`).
    var fullscreen = false
    /// macOS: the window is the mini player (`MiniPlayerWindow`, the
    /// desktop's `window_pip`). Kept from one episode to the next, like
    /// `fullscreen`.
    var miniPlayer = false {
        didSet {
            guard miniPlayer != oldValue else { return }
            if miniPlayer {
                menuOpen = false
                episodesOpen = false
            }
            followFrame(miniPlayer: miniPlayer)
            pictureInPictureChanged()
        }
    }
    /// Flick Frame was on when the mini player opened: it gives way to the
    /// mini player and comes back after it (`frameBeforePip`).
    @ObservationIgnored private var frameBeforeMini = false
    /// Flick Frame is on: the window is already full screen, and the bar's
    /// button leaves Flick Frame (`PlayerView.tsx`).
    var inFrame: Bool { app.frame }
    /// The system's Picture in Picture shows the picture (`PiPController`).
    /// Kept from one episode to the next: the next one plays for it.
    private(set) var systemPiP = false
    /// Picture in Picture of either kind: no Up Next or Skip, and subtitles
    /// enlarged (`MPVOptions.pipSubtitleScale`).
    var pipActive: Bool { miniPlayer || systemPiP }
    /// System Picture in Picture for this player.
    @ObservationIgnored let pip: PiPController
    /// The AirPlay route for this player (task 18).
    @ObservationIgnored let airPlay: AirPlayCoordinator
    /// Media keys, the lock screen and Control Center (task 21a).
    @ObservationIgnored let nowPlaying: NowPlaying
    /// Called once when the player is left.
    @ObservationIgnored var onClose: @MainActor () -> Void = {}

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let screenAwake: ScreenAwake
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let now: () -> Duration
    /// Bumped by every switch and by `leave`: work of an earlier title stops there.
    @ObservationIgnored private var generation = 0
    /// The session plays (or loads) this title: its snapshots count.
    @ObservationIgnored private var listening = false
    /// The item this model last asked the session to play.
    @ObservationIgnored private var playing: ItemRef?
    /// This player's token on the session (D8): it owns the session while
    /// the session's `owner` is this one.
    @ObservationIgnored let owner = PlaybackOwner()
    /// The end (or a failing preroll) was handled for this title.
    @ObservationIgnored private var finished = false
    /// This load reached playing or paused: its position is the title's,
    /// not the 0 of a load (automatic skips and the countdown wait for it).
    @ObservationIgnored private var loadStarted = false
    /// Where this load starts: until the engine reports a position, a load
    /// that does not start at 0 still shows the session's 0.
    @ObservationIgnored private var loadStartMs = 0
    @ObservationIgnored private var committed = false
    /// When this title was asked of the session (wall clock): the server
    /// stamps this playback after it (`AppModel.commitPlayback`).
    @ObservationIgnored private var askedAt = Date()
    /// The profile in use when this player opened (`AppModel.profileEpoch`).
    @ObservationIgnored private let profileEpoch: Int
    @ObservationIgnored private var lastPositionMs: Int?
    @ObservationIgnored private var lastApplied: Applied?
    @ObservationIgnored private var skipKey: String?
    @ObservationIgnored private var autoSkipped: Marker?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var skipTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var playTask: Task<Void, Never>?
    @ObservationIgnored private var detailTasks: [Task<Void, Never>] = []

    private struct Applied: Equatable {
        var position: Int
        var phase: Phase
        var duration: Int?
    }

    /// `pip`: system Picture in Picture (default: the system's, over the
    /// app's session). `airPlay`: the AirPlay route (default: the system's).
    /// `nowPlaying`: the app's Now Playing (default: none; the player
    /// screen passes the system's, `NowPlayingCenter.shared`).
    init(app: AppModel, intent: PlayIntent, clock: any Clock<Duration> = ContinuousClock(), pip: PiPController? = nil, airPlay: AirPlayCoordinator? = nil, nowPlaying: NowPlayingCenter? = nil, screenAwake: ScreenAwake = .shared) {
        self.app = app
        self.screenAwake = screenAwake
        self.intent = intent
        self.profileEpoch = app.profileEpoch
        self.clock = clock
        let now = Self.stopwatch(clock)
        self.now = now
        self.nowPlaying = NowPlaying(center: nowPlaying, now: now) { [images = app.images] in
            await NowPlaying.artwork($0, from: images)
        }
        self.pip = pip ?? PiPController(session: app.player)
        self.airPlay = airPlay ?? AirPlayCoordinator(session: app.player, routes: SystemAirPlayRoutes())
        self.pip.onActiveChange = { [weak self] on in self?.systemPictureInPictureChanged(on) }
        self.pip.onRestore = { [weak self] in self?.restoreFromPictureInPicture() }
        self.pip.onFailure = { [weak self] error in
            guard let self, !self.closed, !self.displaced else { return }
            self.app.show(errorText(error))
        }
        self.airPlay.isOwner = { [weak self] in self?.ownsSession ?? false }
        self.airPlay.here = { [weak self] in self?.herePurpose ?? .local }
        self.airPlay.onFailure = { [weak self] error in
            guard let self, !self.closed, !self.displaced else { return }
            self.app.show(errorText(error))
        }
        self.nowPlaying.model = self
        self.airPlay.onCastingChange = { [weak self] in self?.refreshAwake() }
    }

    /// The screen stays awake only while this title plays here: not paused,
    /// buffering, ended, failed, closed, displaced, nor on an AirPlay receiver.
    /// Every way out (leave, displace, a profile switch) goes through `closed`
    /// or `displaced` or `phase`.
    private func refreshAwake() {
        // Follows the intent to play: a rebuffer or an episode switch (loading after
        // a first frame) keeps the screen on; pause, end, error and idle release.
        let playing = phase == .playing || phase == .buffering || (phase == .loading && started)
        screenAwake.hold(self, playing && !closed && !displaced && airPlay.casting == nil)
    }

    private static func stopwatch<C: Clock>(_ clock: C) -> () -> Duration where C.Duration == Duration {
        let origin = clock.now
        return { origin.duration(to: clock.now) }
    }

    var session: PlayerSession { app.player }

    // MARK: What shows

    var next: MediaItem? { adjacent?.next }
    var previous: MediaItem? { adjacent?.previous }

    /// A watch room is open: the host chooses what plays, nothing starts by itself (`inRoom`).
    var inRoom: Bool { app.watch.inRoom }

    /// A guest does not pick titles (`canPick`): no episode switching, no Up Next.
    var canPick: Bool { app.watch.room?.isHost ?? true }

    /// The room card on screen: gone with the room, and the chat tab with the chat.
    var shownPanel: RoomPanel.Tab? {
        guard let room = app.watch.room, let tab = roomPanel else { return nil }
        return tab == .chat && !room.chatEnabled ? .management : tab
    }

    /// Any panel over the bar (menu, episodes, room).
    var panelOpen: Bool { menuOpen || episodesOpen || shownPanel != nil || infoPanelOpen }

    /// The Watch room and Chat buttons: open that tab, or close the card when it already shows it.
    func togglePanel(_ tab: RoomPanel.Tab) {
        poke()
        roomPanel = shownPanel == tab ? nil : tab
    }

    /// The marker a Skip applies to now (`PlaybackFlow.activeMarker`).
    var activeMarker: Marker? {
        PlaybackFlow.activeMarker(markers, positionMs: positionMs, hasNext: next != nil)
    }

    var skipMode: SkipMode { PlaybackFlow.skipMode(for: activeMarker, settings: app.settings) }

    /// A Skip button for the active marker (*Intros and recaps* / *Credits* on Button).
    var showsSkip: Bool { activeMarker != nil && skipMode == .button }

    /// The Up Next rule (`PlaybackFlow.showsNextUp`); drives the countdown.
    /// Not while casting: the receiver plays to the end, then the next
    /// episode goes to it (the desktop's `!cast.active`).
    var showsNextUp: Bool {
        casting == nil && PlaybackFlow.showsNextUp(positionMs: positionMs, durationMs: durationMs, markers: markers, hasNext: next != nil, dismissed: nextDismissed, settings: app.settings)
    }

    /// The Up Next card gives way to a Skip button; none in Picture in Picture.
    var nextUpVisible: Bool { showsNextUp && canPick && !showsSkip && !pipActive }

    /// The controls show: the timer, or not playing, or a panel open.
    /// While casting the controls stay, as the desktop's cast overlay.
    var chromeVisible: Bool { chrome || phase != .playing || panelOpen || casting != nil }

    /// The AirPlay receiver showing the video (`AirPlayCoordinator.casting`).
    var casting: AirPlayRoute? { displaced ? nil : airPlay.casting }

    /// Not under the error screen (M4), as the preroll's Skip.
    var skipButtonVisible: Bool { showsSkip && error == nil && !pipActive && (!skipExpired || chromeVisible) }

    /// The Skip of a preroll: always offered, 12 s on its own, then with the controls.
    var prerollSkipVisible: Bool { intent.preroll != nil && error == nil && !pipActive && (!skipExpired || chromeVisible) }

    /// Seconds the Next Episode button takes to fill (*Countdown*).
    var countdownTotal: Int { app.settings.playback.autoplayCountdownSecs }

    /// The timeline's position now, moving between the engine's reports.
    func shownPositionMs() -> Int { timeline.position(now: now()) }

    // MARK: Lifecycle

    /// Opens the playback: prerolls first at a fresh start of a title (the
    /// server gets 3 s to name them), then the title. Once.
    func start() {
        guard !closed, watch == nil else { return }
        #if os(macOS)
        // *Fullscreen on play* (D13): once, as the playback opens; the
        // episodes that follow keep whatever the window is then (`restart`).
        // Flick Frame is already full screen.
        if app.settings.playback.fullscreenOnPlay && !app.frame { fullscreen = true }
        #endif
        observe()
        // The route is followed from here on, for this player only.
        airPlay.follow()
        nowPlaying.follow()
        poke()
        launch()
    }

    /// Leaves the player: the title stops (its Stop report is sent) and
    /// Home reads again with the progress made (P4).
    func leave() {
        guard !closed else { return }
        commitProgress()
        generation += 1
        cancelTitleTasks()
        // Only before the session is asked: once it is, `session.stop()` ends
        // the start as today (a cancelled request would surface its own
        // error, which a watch room would hear instead). Never in a room: a
        // cancelled `routePlay` would leave the room unaware of the abandoned title.
        if !listening && !app.watch.inRoom { playTask?.cancel() }
        hideTask?.cancel()
        watch?.cancel()
        pip.close()
        airPlay.close()
        nowPlaying.close()
        if pipActive && ownsSession { session.setPictureInPicture(false) }
        // Only this player's title: one another window started (the same
        // title included) plays on.
        if session.owner == owner { session.stop() }
        restoreFrame()
        closed = true
        onClose()
    }

    /// The title ended: the next preroll (or the title after the last one),
    /// else the next episode with *Play next episode automatically*, else out.
    /// Once per title.
    func handleEnded() {
        guard !finished, !closed else { return }
        finished = true
        if intent.preroll != nil {
            advancePreroll()
        } else if next != nil && !inRoom && app.settings.playback.autoplayNext {
            playNext()
        } else {
            leave()
        }
    }

    // MARK: Actions

    /// Shows the controls; they hide after 3.5 s of playback with no panel open.
    func poke() {
        chrome = true
        hideTask?.cancel()
        hideTask = Task { [weak self, clock] in
            do { try await clock.sleep(for: PlaybackFlow.hideAfter) } catch { return }
            guard let self, self.phase == .playing, !self.panelOpen else { return }
            // A preview nobody sees any more is never committed by a later select.
            self.scrub = nil
            self.chrome = false
        }
    }

    /// Seeks; the timeline jumps at once.
    func seek(to ms: Int) {
        timeline.seek(to: ms, now: now())
        positionMs = Self.second(timeline.basePos)
        seeks += 1
        send(.seekAbsolute(ms: ms))
        evaluate()
    }

    /// ±10 s (`PlaybackFlow.seekStepMs`) or any step, from the position shown.
    func seek(by deltaMs: Int) {
        timeline.seek(to: shownPositionMs() + deltaMs, now: now())
        positionMs = Self.second(timeline.basePos)
        seeks += 1
        send(.seekRelative(ms: deltaMs))
        evaluate()
    }

    func togglePause() {
        send(.togglePause)
    }

    /// The picture fills the screen, its black bars cropped (a pinch on
    /// iPhone and iPad), else it shows whole. A viewing choice for this
    /// player: the next episode, a quality change or an engine fallback
    /// opens the same way (sent again as each load starts, `apply`).
    private(set) var fill = false

    func toggleFill() {
        fill.toggle()
        send(.setFill(fill))
    }

    /// Audio and subtitle delays, ms (positive: later than the picture), mpv
    /// only. Viewing choices for this player, as `fill`: sent again as each load starts.
    private(set) var audioDelayMs = 0
    private(set) var subtitleDelayMs = 0
    /// ±10 s: past that the file is out of sync, not the room.
    nonisolated static let delayLimitMs = 10_000

    func setAudioDelay(_ ms: Int) {
        audioDelayMs = min(Self.delayLimitMs, max(-Self.delayLimitMs, ms))
        send(.setAudioDelay(ms: audioDelayMs))
    }

    func setSubtitleDelay(_ ms: Int) {
        subtitleDelayMs = min(Self.delayLimitMs, max(-Self.delayLimitMs, ms))
        send(.setSubtitleDelay(ms: subtitleDelayMs))
    }

    // MARK: Scrubbing (tvOS)

    /// A swipe starts from the position shown; nothing without a duration.
    func beginScrub() {
        guard durationMs != nil else { return }
        let at = shownPositionMs()
        scrub = Scrub(originMs: at, targetMs: at)
        poke()
    }

    /// `dx`: the finger's move across the surface, −2…2 for its whole width.
    func moveScrub(dx: Double) {
        guard let scrub else { return }
        self.scrub = scrub.moved(byFraction: dx / 2, durationMs: durationMs)
        poke()
    }

    /// Select: a seek like any other (in a room, the room hears it).
    func commitScrub() {
        guard let scrub else { return }
        self.scrub = nil
        seek(to: scrub.targetMs)
    }

    func cancelScrub() {
        scrub = nil
    }

    /// Full screen / Exit full screen, and a double click on the picture
    /// (macOS). Flick Frame is already full screen: this leaves the Frame,
    /// and the window's exit sets `fullscreen` back (`WindowFullscreen`).
    func toggleFullscreen() {
        poke()
        if app.frame {
            app.setFrame(false)
            return
        }
        fullscreen.toggle()
    }

    /// The desktop's `setPipMode`: the mini player moves the window itself
    /// (`MiniPlayerWindow`), so only the layout switches.
    private func followFrame(miniPlayer on: Bool) {
        if on {
            frameBeforeMini = app.frame
            if frameBeforeMini { app.setFrame(false, moveWindow: false) }
        } else {
            restoreFrame()
        }
    }

    /// Flick Frame comes back after the mini player, closed or left.
    private func restoreFrame() {
        guard frameBeforeMini else { return }
        frameBeforeMini = false
        app.setFrame(true, moveWindow: false)
    }

    // MARK: Picture in Picture

    /// The bar's Picture in Picture button: the mini player on macOS (any
    /// engine, D15), the system's elsewhere.
    func pictureInPicture() {
        #if os(macOS)
        miniPlayer = true
        #else
        if systemPiP { pip.stop() } else { startSystemPictureInPicture() }
        #endif
    }

    /// The desktop's `setPipMode(false)`: double click, Back or "Back to the
    /// full player"; the window takes its size, place and state again.
    func exitMiniPlayer() {
        guard miniPlayer else { return }
        miniPlayer = false
        poke()
    }

    /// System Picture in Picture (`PiPController.start`): directly, or once
    /// the title is relaunched on the system player; a failure says so in a toast.
    func startSystemPictureInPicture() {
        guard ownsSession else { return }
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            do { try await self.pip.start() } catch {
                guard mine == self.generation, !self.closed else { return }
                self.app.show(errorText(error))
            }
        }
    }

    private func systemPictureInPictureChanged(_ on: Bool) {
        guard systemPiP != on else { return }
        systemPiP = on
        pictureInPictureChanged()
    }

    /// The PiP window's "back to the app": the full player again.
    private func restoreFromPictureInPicture() {
        #if os(macOS)
        exitMiniPlayer()
        #endif
        poke()
    }

    /// Subtitles follow the picture's size (`set_pip` in `window_pip`).
    private func pictureInPictureChanged() {
        guard ownsSession else { return }
        session.setPictureInPicture(pipActive)
    }

    /// The volume, 0–100 as the bar shows it; turning it up unmutes.
    func setVolume(_ volume: Int) {
        if session.snapshot.muted && volume > 0 { send(.setMute(false)) }
        send(.setVolume(Double(volume)))
    }

    func setMuted(_ muted: Bool) {
        send(.setMute(muted))
    }

    /// What the session reports for this title (`nil`: another title, or nothing yet).
    var snapshot: PlayerSnapshot? {
        let snapshot = session.snapshot
        return snapshot.item == intent.item && !displaced ? snapshot : nil
    }

    func playNext() {
        guard let next else { return }
        switchTo(next.id)
    }

    func playPrevious() {
        guard let previous else { return }
        switchTo(previous.id)
    }

    /// A preroll is over (or skipped): the next clip, then the title itself.
    func advancePreroll() {
        guard let chain = intent.preroll else { return }
        if let clip = chain.rest.first {
            restart(PlayIntent(item: clip, startMs: 0, lookForPrerolls: false, preroll: PrerollChain(main: chain.main, rest: Array(chain.rest.dropFirst()))))
        } else {
            restart(PlayIntent(item: chain.main, startMs: 0, lookForPrerolls: false))
        }
    }

    /// Plays another item in this player (an episode picked, the next one),
    /// without looking for prerolls.
    func switchTo(_ item: ItemRef, startMs: Int = 0) {
        guard canPick else { return }
        restart(PlayIntent(item: item, startMs: startMs, lookForPrerolls: false))
    }

    /// View Credits: the card and its countdown go.
    func dismissNextUp() {
        countdownTask?.cancel()
        countdown = nil
        nextDismissed = true
    }

    /// Network limit: saved, then the title restarts where it is with the
    /// same version and tracks; a failure says so in a toast.
    func pickQuality(_ bitrate: Int?) async {
        guard bitrate != app.settings.playback.maxBitrate else { return }
        app.settings.playback.maxBitrate = bitrate
        guard ownsSession else { return }
        let mine = generation
        do {
            try await session.reload(settings: app.settings)
        } catch {
            guard mine == generation else { return }
            app.show(errorText(error))
        }
    }

    /// Display resolution: saved and applied live (client-side scaling;
    /// nothing is reloaded or asked of the server). `AppModel` hands every
    /// settings change to the session.
    func pickDisplayLimit(_ height: Int) {
        app.settings.video.maxResolution = height
    }

    /// A subtitle by the server's stream index (`nil`: off), as the menu
    /// lists them; the session relaunches on mpv when the system player
    /// cannot show it.
    func pickSubtitle(streamIndex: Int?) {
        guard ownsSession else { return }
        do { try session.selectSubtitle(streamIndex: streamIndex) } catch { app.show(errorText(error)) }
    }

    // MARK: Player menu

    /// An audio or video track by the engine's id (the session picks
    /// subtitles by server stream only: `pickSubtitle`).
    func selectTrack(_ kind: TrackType, engineID: Int?) {
        send(.selectTrack(kind, engineID: engineID))
    }

    /// *Volume Boost*: saved and applied live (mpv's audio filter; `AppModel`
    /// hands every settings change to the session).
    func setBoost(_ on: Bool) {
        app.settings.audio.volumeBoost = on
    }

    /// *Boost*, 110–300 %: saved and applied live.
    func setBoostPercent(_ percent: Int) {
        app.settings.audio.volumeBoostPercent = min(300, max(110, percent))
    }

    /// The server's subtitle streams of the version playing, as the menu
    /// lists them (empty for another title).
    var subtitleStreams: [SubtitleStream] {
        snapshot == nil ? [] : session.source?.subtitles ?? []
    }

    /// The server stream of the subtitle shown now (`nil`: off), in the
    /// session's own numbering (`PlayerSession.resumeRequest`).
    var subtitleStream: Int? {
        guard snapshot != nil, case .index(let index)? = session.resumeRequest()?.subtitle else { return nil }
        return index
    }

    /// Reads the engine's measures now, then every second on the injected
    /// clock, until the task is cancelled (Playback Info closes). Another
    /// title's measures are never shown.
    func sampleStats(_ each: (LiveStats) -> Void) async {
        while !Task.isCancelled {
            each(snapshot == nil ? LiveStats() : session.stats())
            do { try await clock.sleep(for: .seconds(1)) } catch { return }
        }
    }

    // MARK: Playing a title

    private func launch() {
        let mine = generation
        playTask = Task { [weak self] in await self?.run(mine) }
    }

    private func run(_ mine: Int) async {
        let intent = self.intent
        let provider: any PlaybackProvider
        do {
            provider = try await app.catalog.playbackProvider(intent.item.server)
        } catch {
            guard mine == generation else { return }
            return fail(error)
        }
        guard mine == generation else { return }
        // The title, its markers and its neighbours load at once, as on the
        // desktop (the poster and the title show while prerolls are looked for).
        loadDetails(intent, provider: provider, mine)
        // In a watch room the host chooses what plays: no prerolls.
        if intent.lookForPrerolls && intent.preroll == nil && intent.startMs == 0 && !app.watch.inRoom {
            // The server's prerolls (cinema intros) lead into the title.
            let found = await Self.prerolls(of: intent.item, from: provider, within: PlaybackFlow.prerollLookup, clock: clock)
            guard mine == generation else { return }
            if let clip = found.first {
                return restart(PlayIntent(item: clip, startMs: 0, lookForPrerolls: false, preroll: PrerollChain(main: intent.item, rest: Array(found.dropFirst()))))
            }
        }
        var request = PlayRequest(item: intent.item, startMs: intent.startMs > 0 ? intent.startMs : nil, silent: intent.preroll != nil)
        // In a watch room the room decides what plays and where: the host's
        // title is announced to everybody, a guest's play answers the room.
        let route: PlayRoute
        do throws(FlickError) {
            route = try await app.watch.routePlay(intent.item)
        } catch {
            guard mine == generation else { return }
            // A guest opening something the room is not watching: say so and go back.
            guard error.code == FlickCode.syncOnlyHostMedia.id else { return fail(error) }
            app.show(errorText(error))
            return leave()
        }
        // The room hears how the play went (a joiner's answers its load); not playing is a failure.
        var playFailure: (any Error)? = CancellationError()
        defer {
            switch route {
            case .host: app.watch.hostPlayDone(intent.item)
            case .joiner: app.watch.roomPlayDone(intent.item, failure: playFailure)
            case .normal: break
            }
        }
        guard mine == generation else { return }
        if route != .normal { request.startMs = nil }
        listening = true
        playing = intent.item
        askedAt = Date()
        loadStartMs = request.startMs ?? 0
        // Under system Picture in Picture the next title plays for it, on
        // the system player when it can (its layer is what PiP shows). With
        // an AirPlay receiver chosen it plays there; one that cannot take it
        // says so, and the title plays here.
        let here = herePurpose
        let purpose = airPlay.purpose(else: here, silent: request.silent)
        do {
            if purpose == .airPlay {
                let outcome = try await session.play(request, provider: provider, settings: app.settings, displayID: displayID, purpose: .airPlay, resumingFor: here, owner: owner)
                if let failure = outcome.failure, mine == generation { airPlay.receiverRefused(failure) }
            } else {
                try await session.play(request, provider: provider, settings: app.settings, displayID: displayID, purpose: purpose, owner: owner)
            }
            playFailure = nil
        } catch {
            playFailure = error
            guard mine == generation else { return }
            fail(error)
        }
    }

    /// The title could not start. A preroll that cannot play never stands in
    /// the way of the title.
    private func fail(_ error: any Error) {
        if intent.preroll != nil {
            guard !finished else { return }
            finished = true
            return advancePreroll()
        }
        self.error = Redact.tokens(errorText(error))
        phase = .error
        chrome = true
    }

    /// The title, its markers and its neighbours, each as it arrives. A
    /// preroll has neither markers nor episodes.
    private func loadDetails(_ intent: PlayIntent, provider: any PlaybackProvider, _ mine: Int) {
        let catalog = app.catalog
        let id = intent.item
        detailTasks = [
            Task { [weak self] in
                guard let item = try? await catalog.item(id), let self, mine == self.generation else { return }
                self.item = item
            },
        ]
        guard intent.preroll == nil else { return }
        detailTasks += [
            Task { [weak self] in
                let markers = (try? await provider.markers(id)) ?? []
                guard let self, mine == self.generation else { return }
                self.markers = markers
                self.evaluate()
            },
            Task { [weak self] in
                let adjacent = try? await catalog.adjacent(id)
                guard let self, mine == self.generation else { return }
                self.adjacent = adjacent
                self.evaluate()
            },
        ]
    }

    /// The prerolls the server names within `limit`, else none (a lookup
    /// that fails or is late never holds the title back). The lookup left
    /// behind is cancelled, never waited for.
    private static func prerolls(of item: ItemRef, from provider: any PlaybackProvider, within limit: Duration, clock: any Clock<Duration>) async -> [ItemRef] {
        let once = Once()
        var tasks: [Task<Void, Never>] = []
        let found = await withCheckedContinuation { (continuation: CheckedContinuation<[ItemRef], Never>) in
            once.arm(continuation)
            tasks = [
                Task { once.finish((try? await provider.prerolls(item)) ?? []) },
                Task {
                    try? await clock.sleep(for: limit)
                    once.finish([])
                },
            ]
        }
        for task in tasks { task.cancel() }
        return found
    }

    /// Resumes a continuation with the first answer only.
    private final class Once: Sendable {
        private let continuation = Mutex<CheckedContinuation<[ItemRef], Never>?>(nil)
        func arm(_ c: CheckedContinuation<[ItemRef], Never>) { continuation.withLock { $0 = c } }
        func finish(_ value: [ItemRef]) {
            let c = continuation.withLock { c -> CheckedContinuation<[ItemRef], Never>? in
                defer { c = nil }
                return c
            }
            c?.resume(returning: value)
        }
    }

    /// Another item in place: what the last one showed goes, the window
    /// stays (`fullscreen`, `miniPlayer` and `systemPiP` are left as they
    /// are: `handoff`).
    private func restart(_ next: PlayIntent) {
        guard !closed else { return }
        commitProgress()
        generation += 1
        cancelTitleTasks()
        intent = next
        listening = false
        finished = false
        loadStarted = false
        loadStartMs = 0
        // Displaced, this player plays again: its PiP, AirPlay and Now
        // Playing follow the session again.
        if displaced {
            pip.follow()
            airPlay.follow()
            nowPlaying.follow()
        }
        displaced = false
        committed = false
        lastPositionMs = nil
        lastApplied = nil
        skipKey = nil
        autoSkipped = nil
        markers = []
        adjacent = nil
        item = nil
        error = nil
        phase = .loading
        started = false
        timeline = PlaybackClock()
        durationMs = nil
        positionMs = 0
        countdown = nil
        nextDismissed = false
        skipExpired = false
        scrubMs = nil
        scrub = nil
        menuOpen = false
        infoPanelOpen = false
        episodesOpen = false
        poke()
        launch()
    }

    /// Another window started a title on the one session (D8): this title
    /// was stopped there (its Stop report sent). Its timers stop, nothing here
    /// touches the session again, and the screen shows a stopped player.
    private func displace() {
        guard !displaced else { return }
        commitProgress()
        generation += 1
        cancelTitleTasks()
        countdown = nil
        listening = false
        playing = nil
        displaced = true
        phase = .idle
        chrome = true
        // The session is another window's now: no PiP controller here on its
        // title's layer, and nothing possible from this player; nor does it
        // follow the AirPlay route, nor answer the media keys.
        pip.close()
        airPlay.close()
        nowPlaying.close()
    }

    private func cancelTitleTasks() {
        for task in detailTasks { task.cancel() }
        detailTasks = []
        countdownTask?.cancel()
        countdownTask = nil
        skipTask?.cancel()
        skipTask = nil
    }

    /// Tells the app what the server now has for the title just left, so
    /// every card follows and Home reads again (P4), then again once the
    /// server answered the Stop report (R-T13-1): watched once Up Next's
    /// start is reached, else the resume point. Not for a preroll, a title that never started, or
    /// with *Report progress to servers* off (the server learnt nothing).
    private func commitProgress() {
        guard !committed, started, intent.preroll == nil, app.settings.privacy.reportProgress else { return }
        committed = true
        let position = lastPositionMs ?? positionMs
        // From where Up Next starts (credits, or 30 s before the end), the
        // title counts as watched, next episode or not (R-T13-1).
        let watched = phase == .ended || PlaybackFlow.nextUpStart(durationMs: durationMs, markers: markers).map { position >= $0 } == true
        let patch = watched ? FlagOverride(played: true, positionMs: 0) : FlagOverride(positionMs: position)
        app.commitPlayback(patch, of: intent.item, since: askedAt, epoch: profileEpoch)
    }

    private func send(_ command: PlayerCommand) {
        guard ownsSession else { return }
        try? self.command(command)
    }

    /// The one way the player's controls reach the session (the screen's and
    /// the system's Now Playing): in a watch room, on its title, play / pause /
    /// seek / speed become room commands instead.
    func command(_ command: PlayerCommand) throws(FlickError) {
        if app.watch.intercept(command) { return }
        try session.command(command)
    }

    /// What playing here means now: for system Picture in Picture while it
    /// shows, else in the window.
    private var herePurpose: PlaybackPurpose { systemPiP ? .pictureInPicture : .local }

    /// The session plays the title this model asked for, started by this
    /// player (its `owner`): commands may go to it.
    var ownsSession: Bool {
        guard let playing, playing == intent.item else { return false }
        return session.owner == owner && session.nowPlaying.item == playing
    }

    // MARK: Following the session

    private func observe() {
        let session = self.session
        watch = Task { [weak self] in
            // The owner too: another window starting the same title may
            // leave the snapshot as it was.
            for await (snapshot, _) in Observations({ @MainActor in (session.snapshot, session.owner) }) {
                guard let self, !self.closed else { return }
                self.apply(snapshot)
            }
        }
    }

    /// One snapshot of the session for this title.
    func apply(_ snapshot: PlayerSnapshot) {
        guard !closed, listening else { return }
        // Read live, not from the snapshot (it may be one change behind):
        // another window started a title (this one included) on the session.
        if session.owner != owner { return displace() }
        guard snapshot.item == intent.item, snapshot.phase != .idle else { return }
        // The AirPlay receiver failed: the coordinator brings the title back
        // here at once (toast FLK-CAST-005), so no "Playback stopped".
        if airPlay.recovers(snapshot) { return }
        let applied = Applied(position: snapshot.positionMs, phase: snapshot.phase, duration: snapshot.durationMs)
        if applied != lastApplied {
            lastApplied = applied
            let at = now()
            let shown = timeline.position(now: at)
            timeline.apply(state: snapshot, now: at)
            // Further than the timeline ever runs ahead: a seek made elsewhere.
            if abs(timeline.basePos - shown) > PlaybackClock.maxAheadMs { seeks += 1 }
            if timeline.durationMs != durationMs { durationMs = timeline.durationMs }
        }
        if snapshot.phase != phase {
            phase = snapshot.phase
            // The title restarts where it was (quality, engine fallback).
            if phase == .loading, let lastPositionMs { loadStartMs = lastPositionMs }
            // Paused or loading keeps the controls up.
            if phase == .playing { poke() } else { chrome = true }
        }
        if phase == .playing { started = true }
        if phase == .loading {
            loadStarted = false
        } else if phase == .playing || phase == .paused, !loadStarted, loadStartMs == 0 || snapshot.positionMs != 0 {
            loadStarted = true
            // A new engine starts with the whole picture: fill is sent again.
            if fill { send(.setFill(true)) }
            if audioDelayMs != 0 { send(.setAudioDelay(ms: audioDelayMs)) }
            if subtitleDelayMs != 0 { send(.setSubtitleDelay(ms: subtitleDelayMs)) }
        }
        if started && [.playing, .paused, .buffering].contains(phase) { lastPositionMs = snapshot.positionMs }
        if phase == .error {
            if intent.preroll != nil {
                guard !finished else { return }
                finished = true
                return advancePreroll()
            }
            if error == nil { error = snapshot.error }
        }
        positionMs = Self.second(timeline.basePos)
        evaluate()
        if phase == .ended { handleEnded() }
    }

    /// Skip buttons, automatic skips and the countdown, for the position now.
    private func evaluate() {
        guard !closed else { return }
        let marker = activeMarker
        let mode = PlaybackFlow.skipMode(for: marker, settings: app.settings)
        // Skip buttons stay up 12 s, then go until the controls come back.
        let key: String? =
            if intent.preroll != nil { "preroll" } else if let marker, mode == .button { "\(marker.kind.rawValue):\(marker.startMs)" } else { nil }
        if key != skipKey {
            skipKey = key
            skipExpired = false
            skipTask?.cancel()
            skipTask = nil
            if let key {
                let mine = generation
                skipTask = Task { [weak self, clock] in
                    do { try await clock.sleep(for: PlaybackFlow.skipShown) } catch { return }
                    guard let self, mine == self.generation, self.skipKey == key else { return }
                    self.skipExpired = true
                }
            }
        }
        // Not on the 0 of a load (a start, a quality reload): on the title's position.
        guard loadStarted else { return }
        if let marker, mode == .auto {
            if autoSkipped != marker {
                autoSkipped = marker
                return seek(to: marker.endMs)
            }
        } else {
            autoSkipped = nil
        }
        if showsNextUp && !inRoom && app.settings.playback.autoplayNext && countdown == nil { startCountdown() }
    }

    /// Next Episode fills over *Countdown* seconds; when it is full, the next episode starts.
    private func startCountdown() {
        countdown = app.settings.playback.autoplayCountdownSecs
        let mine = generation
        countdownTask?.cancel()
        countdownTask = Task { [weak self, clock] in
            while let left = self?.countdownLeft(mine) {
                if left <= 0 {
                    self?.countdownDone(mine)
                    return
                }
                do { try await clock.sleep(for: .seconds(1)) } catch { return }
                self?.countdownTick(mine)
            }
        }
    }

    private func countdownLeft(_ mine: Int) -> Int? {
        mine == generation ? countdown : nil
    }

    private func countdownTick(_ mine: Int) {
        guard mine == generation, let left = countdown else { return }
        countdown = left - 1
    }

    private func countdownDone(_ mine: Int) {
        guard mine == generation else { return }
        countdown = nil
        playNext()
    }

    private static func second(_ ms: Int) -> Int { max(0, ms) / 1000 * 1000 }
}
