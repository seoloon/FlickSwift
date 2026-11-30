import Foundation
import Observation
import os
import FlickCore
import FlickNet
import FlickPlayback
import FlickCapabilities
import FlickCatalog

/// The playback session: negotiation, loading, engine events, runtime
/// reconciliation and server reports. One per app (D8).
///
/// Port of `DESK/crates/player/src/session.rs` (`start`, `negotiate_and_load`,
/// `handle`, `stop_current`, `send_report`, `current_tracks`,
/// `apply_track_selection`), of `play`, `command`, `resume_request`,
/// `set_pip`, `apply_settings`, `snapshot`, `stats`, `now_playing`,
/// `live_timing` and `shutdown` in `DESK/crates/player/src/lib.rs`, and of
/// `play`, `player_reload`, `player_command`, `player_snapshot` and
/// `player_stats` in `DESK/app/src/commands/playback.rs`.
///
/// The UI observes `snapshot` (the desktop's `PlayerEvent` stream: state,
/// tracks, chapters, decision, end and error all land in it). Every engine
/// is subscribed once: its `events` stream is iterated by one task until the
/// engine shuts down; a fallback makes a new engine and a new subscription.
/// Intervals use the injected clock.
@MainActor
@Observable
public final class PlayerSession {
    public internal(set) var snapshot = PlayerSnapshot() {
        didSet {
            // Never on a position tick: of the snapshot the route reads the
            // tracks and the decision (the start, the engine and the title
            // refresh it themselves).
            guard snapshot.tracks != oldValue.tracks || snapshot.phase != oldValue.phase || snapshot.item != oldValue.item || snapshot.decision != oldValue.decision else { return }
            refreshPictureInPictureRoute()
        }
    }
    /// The engine of the current (or last) title; its layer is the picture.
    public internal(set) var engine: (any PlayerEngine)? {
        didSet { refreshPictureInPictureRoute() }
    }
    /// How Picture in Picture would happen now (`PictureInPicture.swift`):
    /// worked out again only when what it depends on changes, never on a
    /// position tick, so a view reading it does not follow the position.
    public internal(set) var pictureInPictureRoute = PictureInPictureRoute.unavailable
    /// What `pictureInPictureRoute` was worked out from.
    @ObservationIgnored var pictureInPictureKey: PictureInPictureKey?
    /// Decisions made for `pictureInPictureRoute` so far (tests).
    @ObservationIgnored var pictureInPictureDecisions = 0
    /// Who started the title loading or playing (or the last one): set by
    /// every start, kept by the relaunches of that title. A player screen
    /// owns the session while this is its own token (D8).
    public internal(set) var owner: PlaybackOwner?
    /// The window side of *Match frame rate and dynamic range* (tvOS, D12);
    /// the player screen binds it (`WindowDisplayCriteria`).
    @ObservationIgnored public var displayCriteria: (any DisplayCriteriaTarget)?

    @ObservationIgnored let engines: any EngineFactory
    @ObservationIgnored let capabilities: CapabilityManager
    @ObservationIgnored let now: () -> Duration
    @ObservationIgnored let os: OSKind
    @ObservationIgnored let mpv: MPVAbilities
    @ObservationIgnored let catalog: Catalog?
    @ObservationIgnored let audioSession: any PlaybackAudioSession
    @ObservationIgnored let reporter = ProgressReporter()
    @ObservationIgnored let log = Logger(subsystem: "com.seoloon.flick", category: "playback")

    @ObservationIgnored var current: Current? {
        didSet { refreshPictureInPictureRoute() }
    }
    /// Bumped by every engine made: events of an engine that was replaced are dropped.
    @ObservationIgnored var engineToken = 0
    /// Bumped by every start and stop: a start that was overtaken stops there.
    @ObservationIgnored var generation = 0
    @ObservationIgnored var pip = false
    /// The settings last given (`play`, `applySettings`), for `setPictureInPicture`.
    @ObservationIgnored var lastSettings: Settings?
    @ObservationIgnored var audioActive = false
    @ObservationIgnored var audioTask: Task<Void, Never>?
    /// Relaunches and cache invalidations in flight (`idle`); each one
    /// removes itself when it is done.
    @ObservationIgnored var work: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored var nextWork = 0
    /// Items whose Stop report is not answered yet (or whose cached detail is
    /// not forgotten yet), with the latest `forgetWhenReported` for each.
    @ObservationIgnored var forgetting: [ItemRef: Int] = [:]
    /// `reported(_:)` calls waiting for a title to stop or a report to land.
    @ObservationIgnored var reportWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var nextWaiter = 0
    /// What the engine last said of its pause (`paused` events of the current
    /// engine, title or not): the desktop reads mpv's `pause` at the start.
    @ObservationIgnored var enginePaused = false
    /// What the last play / pause command asked for, until the engine reports a pause change.
    @ObservationIgnored var pauseAsked: Bool?
    /// A pause the engine reports that no command asked for, while the title
    /// was playing: the system's (the PiP window's button, headphones
    /// unplugged, an audio interruption). A watch room takes it as the
    /// person's own pause, not a drift to undo.
    @ObservationIgnored public var onExternalPause: (@MainActor () -> Void)?
    /// Engine events handled so far, from any engine (tests wait on it).
    @ObservationIgnored var handledEvents = 0
    /// The buffered end reported while playing, applied with the next
    /// position: one snapshot change per report instead of two.
    @ObservationIgnored var pendingBufferedMs: Int?

    /// `abilities`: what mpv can do here (default `MPVAbilities.current(os)`,
    /// D1). `catalog`: forgets each played item once its Stop report is sent
    /// (its resume point changed). `audioSession`: set up before the first load.
    public init(
        engines: any EngineFactory,
        capabilities: CapabilityManager,
        clock: any Clock<Duration> = ContinuousClock(),
        os: OSKind = .current,
        abilities: MPVAbilities? = nil,
        catalog: Catalog? = nil,
        audioSession: any PlaybackAudioSession = SystemPlaybackAudioSession()
    ) {
        self.engines = engines
        self.capabilities = capabilities
        self.now = Self.stopwatch(clock)
        self.os = os
        self.mpv = abilities ?? .current(os)
        self.catalog = catalog
        self.audioSession = audioSession
    }

    private static func stopwatch<C: Clock>(_ clock: C) -> () -> Duration where C.Duration == Duration {
        let origin = clock.now
        return { origin.duration(to: clock.now) }
    }

    // MARK: - Commands (`DESK/app/src/commands/playback.rs`)

    /// Plays a title: `ClientProfiles.make` → `playbackInfo` → the offer
    /// (`sourceID`, else the first) → original language → `decide` →
    /// `stream` → the engine (reused when of the same kind) → `load`. The
    /// title playing before is stopped first (its Stop report is sent).
    /// `owner`: the player screen asking (`owner`, D8).
    @discardableResult
    public func play(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose = .local, owner: PlaybackOwner? = nil) async throws(FlickError) -> PlaybackDecision {
        try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, owner: owner)
    }

    /// Restarts the current title where it is with new settings (a quality
    /// change from the player menu), keeping version and tracks (`player_reload`).
    @discardableResult
    public func reload(settings: Settings) async throws(FlickError) -> PlaybackDecision {
        guard let s = current, let request = resumeRequest() else { throw Self.nothingPlaying }
        return try await start(request, provider: s.provider, settings: settings, displayID: s.displayID, purpose: s.purpose, owner: s.owner, nativeFailure: s.nativeFailure)
    }

    /// `switchPurpose(_:resumingFor: nil)` (`PlayerSession+Purpose.swift`).
    @discardableResult
    public func switchPurpose(_ purpose: PlaybackPurpose) async throws(FlickError) -> PlaybackDecision {
        try await switchPurpose(purpose, resumingFor: nil).decision
    }

    /// A command for the engine (`player_command`). `.stop` stops the title
    /// and sends its Stop report. Subtitles picked by the server's stream go
    /// through `selectSubtitle(streamIndex:)`.
    public func command(_ command: PlayerCommand) throws(FlickError) {
        guard let engine else { throw Self.notRunning }
        if case .stop = command {
            stop()
            return
        }
        switch command {
        case .setPause(let on): pauseAsked = on
        case .togglePause: pauseAsked = !enginePaused
        default: break
        }
        try engine.send(command)
    }

    /// Picks a subtitle by the server's stream index (`nil`: off), as the
    /// player menu lists them. On the system player, a subtitle it cannot show
    /// (PGS, ASS, an external file, a server stream's: `NativeEligibility`)
    /// relaunches the title on mpv at the same position with that subtitle.
    /// Otherwise the engine's track for that stream is selected; a stream the
    /// engine does not have (a server stream holds only the requested
    /// tracks) relaunches the title with it.
    public func selectSubtitle(streamIndex: Int?) throws(FlickError) {
        guard let engine else { throw Self.notRunning }
        guard let s = current else { throw Self.nothingPlaying }
        guard let index = streamIndex else {
            try engine.send(.selectTrack(.sub, engineID: nil))
            return
        }
        if engine.kind == .native && nativeRefuses(subtitle: index, s) {
            relaunch(s, subtitle: index)
            return
        }
        let external = s.target.externalSubtitles.first { $0.streamIndex == index }?.url.absoluteString
        guard let id = MPVTracks.engineID(in: snapshot.tracks, kind: .sub, streamIndex: index, externalURL: external) else {
            relaunch(s, subtitle: index)
            return
        }
        try engine.send(.selectTrack(.sub, engineID: id))
    }

    /// The request that restarts the current title where it is, on the same
    /// version and tracks; `nil` when nothing plays. Port of `resume_request`
    /// and `current_tracks`: in Direct Play, the tracks picked in the engine
    /// come back in provider numbering (container index, or the URL of an
    /// external subtitle); a server stream only holds the requested tracks.
    /// Before the title started, the position is the requested start; a
    /// preroll stays silent. The title restarts playing, as the desktop's
    /// `player_reload` does (a quality or subtitle reload, the mpv fallback);
    /// `keepingPause` (a purpose switch: Picture in Picture, AirPlay, which
    /// the desktop does not have) restarts a paused title paused (R-T18-4).
    public func resumeRequest(keepingPause: Bool = false) -> PlayRequest? {
        guard let s = current else { return nil }
        let decidedSubtitle: TrackRequest =
            switch s.decision.subtitles {
            case .local(let index, _), .burnIn(let index): .index(index)
            case .none: .off
            }
        let decidedAudio = s.decision.audioStream.map(TrackRequest.index) ?? .auto
        var audio = decidedAudio
        var subtitle = decidedSubtitle
        let tracks = snapshot.tracks
        if s.delivery == .directPlay && !tracks.isEmpty {
            func selected(_ kind: TrackType) -> Track? { tracks.first { $0.kind == kind && $0.selected } }
            func providerIndex(_ t: Track) -> Int? {
                t.streamIndex ?? t.externalURL.flatMap { url in s.target.externalSubtitles.first { $0.url.absoluteString == url }?.streamIndex }
            }
            audio = selected(.audio).flatMap(providerIndex).map(TrackRequest.index) ?? decidedAudio
            subtitle = selected(.sub).map { t in providerIndex(t).map(TrackRequest.index) ?? decidedSubtitle } ?? .off
        }
        return PlayRequest(
            item: s.request.item,
            sourceID: s.decision.sourceID,
            startMs: s.started ? snapshot.positionMs : s.startMs,
            audio: audio,
            subtitle: subtitle,
            silent: s.request.silent,
            startPaused: keepingPause && (s.started ? snapshot.phase == .paused : s.request.startPaused)
        )
    }

    /// Settings that change while playing (styles, hwdec, volume…), applied
    /// to the engine at once; the rest (quality, passthrough, engine choice…)
    /// waits for the next start, which also takes these for a relaunch of
    /// this title (a purpose switch, a fallback). While a title plays, its
    /// volume and audio filters stay the session's. `AppModel` calls it on
    /// every settings change, as the desktop's `settings_set` does.
    public func applySettings(_ settings: Settings) {
        lastSettings = settings
        current?.requestedSettings = settings
        engine?.apply(settings: settings, playing: current?.decision.audio, pip: pip)
    }

    /// Picture in Picture: the picture is a fraction of the screen, so
    /// subtitles are enlarged (`MPVOptions.pipSubtitleScale`).
    public func setPictureInPicture(_ on: Bool) {
        pip = on
        guard let settings = lastSettings else { return }
        engine?.apply(settings: settings, playing: current?.decision.audio, pip: on)
    }

    /// The version the current title was decided for (`snapshot.decision`):
    /// the player menu lists its subtitle streams. `nil` when nothing plays.
    public var source: MediaSource? {
        current?.offer.source
    }

    /// Measured values for Technical Details (`player_stats`).
    public func stats() -> LiveStats {
        engine?.stats() ?? LiveStats()
    }

    /// Unthrottled timing for the watch-together sync; `nil` without a title.
    public func liveTiming() -> LiveTiming? {
        guard current != nil else { return nil }
        return engine?.liveTiming()
    }

    /// Which item is loaded and in what phase.
    public var nowPlaying: (item: ItemRef?, phase: Phase) {
        (snapshot.item, snapshot.phase)
    }

    /// Stops the title (Stop report), clears the display criteria and
    /// releases the audio session. The engine stays ready for the next title.
    public func stop() {
        generation += 1
        if !stopCurrent() { engine?.stop() }
        snapshot.phase = .idle
        if os == .tvOS { displayCriteria?.setDisplayCriteria(nil) }
        deactivateAudioSession()
        wakeReportWaiters()
    }

    /// Stops playback, sends the final report and releases the engine.
    public func shutdown() {
        stop()
        engine?.shutdown()
        engine = nil
    }

    /// Returns once every report sent so far is answered (failed ones
    /// included): what quitting waits for, bounded (`AppModel.prepareToQuit`).
    public func reportsAnswered() async {
        await reporter.idle()
    }

    // MARK: - Start (`start` / `negotiate_and_load`)

    static var nothingPlaying: FlickError { .invalid(FlickCode.playNothing.tag("Nothing is playing.")) }
    static var notRunning: FlickError { .playback(FlickCode.plrNotRunning.tag("The video engine is not running. Restart Flick.")) }

    /// An error as the player screen shows it: the desktop's `"{e} ({code})"`,
    /// with any credential a server quoted masked.
    static func shown(_ error: FlickError) -> String {
        Redact.tokens("\(error.message) (\(error.code))")
    }

    func start(
        _ request: PlayRequest,
        provider: any PlaybackProvider,
        settings requested: Settings,
        displayID: String?,
        purpose: PlaybackPurpose,
        owner: PlaybackOwner?,
        nativeFailure: DecisionReason? = nil
    ) async throws(FlickError) -> PlaybackDecision {
        // Loading, playing or failed, the title's state changed: whoever
        // waits on `reported(_:)` looks again.
        defer { wakeReportWaiters() }
        stopCurrent()
        generation += 1
        let mine = generation
        self.owner = owner
        lastSettings = requested
        snapshot.phase = .loading
        snapshot.item = request.item
        snapshot.error = nil
        snapshot.positionMs = 0
        snapshot.durationMs = nil
        snapshot.bufferedMs = nil
        pendingBufferedMs = nil
        snapshot.volume = Double(requested.audio.volume)
        snapshot.muted = false
        do throws(FlickError) {
            return try await negotiateAndLoad(request, provider: provider, settings: requested, displayID: displayID, purpose: purpose, owner: owner, nativeFailure: nativeFailure, generation: mine)
        } catch {
            guard mine == generation else { throw error }
            snapshot.phase = .error
            snapshot.error = Self.shown(error)
            log.error("playback could not start: \(Redact.tokens(error.message), privacy: .public) (\(error.code, privacy: .public))")
            throw error
        }
    }

    func negotiateAndLoad(
        _ request: PlayRequest,
        provider: any PlaybackProvider,
        settings requested: Settings,
        displayID: String?,
        purpose: PlaybackPurpose,
        owner: PlaybackOwner?,
        nativeFailure: DecisionReason?,
        generation mine: Int
    ) async throws(FlickError) -> PlaybackDecision {
        var settings = requested
        if request.silent { settings.privacy.reportProgress = false }
        let caps = await capabilityReport()
        try stillCurrent(mine)
        let profile = ClientProfiles.make(caps: caps, settings: settings)
        // Independent of the offers: read while they are asked for. It never
        // throws; an early throw below cancels it.
        let item = request.item
        async let language = OriginalLanguage.of(item, provider: provider)
        let info = try await Self.flick { try await provider.playbackInfo(request.item, profile: profile) }
        try stillCurrent(mine)
        let found: SourceOffer? =
            if let id = request.sourceID { info.offers.first { $0.source.id == id } } else { info.offers.first }
        guard let offer = found else {
            throw .playback(FlickCode.playNoVersion.tag("The server returned no playable version of this title."))
        }

        let originalLanguage = await language
        try stillCurrent(mine)
        let context = EngineContext(choice: nativeFailure == nil ? settings.playback.playerEngine : .alwaysMPV, mpv: mpv, purpose: purpose)
        let input = DecisionInput(offer: offer, caps: caps, displayID: displayID, settings: settings, audio: request.audio, subtitle: request.subtitle, originalLanguage: originalLanguage, engine: context)
        var decision: PlaybackDecision
        do {
            decision = try DecisionEngine.decide(input)
        } catch {
            throw .playback(FlickCode.playBlocked.tag(error.message))
        }
        if let nativeFailure {
            // *Always mpv* keeps the system player only for AirPlay (D4): the
            // title cannot be played after the system player failed on it.
            guard decision.engine == .mpv else {
                throw .playback(FlickCode.plrNative.tag("The system player could not play this file, and AirPlay needs it."))
            }
            // The fallback forced *Always mpv*; the user did not choose it,
            // so its reason gives way to the failure's.
            if let i = decision.reasons.firstIndex(where: { $0.code == ReasonCode.engineAlwaysMPV }), settings.playback.playerEngine != .alwaysMPV {
                decision.reasons[i] = nativeFailure
            } else {
                decision.reasons.append(nativeFailure)
            }
        }
        log.info("decision item=\(request.item.description, privacy: .public) label=\(decision.label.rawValue, privacy: .public) engine=\(decision.engine.rawValue, privacy: .public) reasons=\(decision.reasons.map(\.code).joined(separator: ","), privacy: .public)")

        let subtitleIndex: Int? =
            switch decision.subtitles {
            case .local(let index, _), .burnIn(let index): index
            case .none: nil
            }
        let startMs = request.startMs ?? 0
        let stream = StreamRequest(item: request.item, sourceID: decision.sourceID, playSessionID: info.playSessionID, delivery: decision.delivery, audioIndex: decision.audioStream, subtitleIndex: subtitleIndex, startMs: startMs)
        let target = try await Self.flick { try await provider.stream(stream) }
        try stillCurrent(mine)

        let display = displayID.flatMap(caps.display) ?? caps.primaryDisplay
        let device = settings.audio.device.flatMap(caps.audio.device) ?? caps.audio.defaultOutput
        let audioStream = decision.audioStream.flatMap { i in offer.source.audio.first { $0.index == i } }

        await activateAudioSession()
        try stillCurrent(mine)
        let engine = try ensureEngine(decision.engine)
        setDisplayCriteria(decision, source: offer.source, settings: settings)
        try engine.load(EngineLoad(target: target, startMs: startMs, decision: decision, settings: settings, display: display, device: device, source: offer.source))

        snapshot.appliedOptions = engine.appliedOptions
        snapshot.decision = decision
        snapshot.engine = engine.kind
        snapshot.tracks = []
        snapshot.chapters = []
        current = Current(
            provider: provider,
            request: request,
            requestedSettings: requested,
            settings: settings,
            displayID: displayID,
            purpose: purpose,
            owner: owner,
            offer: offer,
            input: input,
            playSessionID: info.playSessionID,
            decision: decision,
            target: target,
            display: display,
            device: device,
            sourceAudioChannels: audioStream?.channels ?? 2,
            spatialAudio: audioStream?.spatial != nil,
            startMs: startMs,
            nativeFailure: nativeFailure,
            lastReport: now()
        )
        return decision
    }

    func stillCurrent(_ mine: Int) throws(FlickError) {
        guard mine == generation else {
            throw .playback(FlickCode.playOther.tag("This playback was stopped or replaced before it started."))
        }
    }

    /// The cached report, probed again once when it has no display (the
    /// first probe can run before any window scene is connected).
    func capabilityReport() async -> CapabilityReport {
        let report = await capabilities.report()
        guard report.displays.isEmpty else { return report }
        return await capabilities.refresh()
    }

    static func flick<T: Sendable>(_ body: () async throws -> T) async throws(FlickError) -> T {
        do {
            return try await body()
        } catch let error as FlickError {
            throw error
        } catch {
            throw .playback(FlickCode.playOther.tag(Redact.tokens(String(describing: error))))
        }
    }

    /// The engine the decision asks for: the current one when it is of that
    /// kind, else a new one (the old one shut down) with its own subscription.
    func ensureEngine(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine {
        if let engine, engine.kind == kind { return engine }
        if let old = engine {
            engine = nil
            old.stop()
            old.shutdown()
        }
        let made = try engines.make(kind)
        if pip, let settings = lastSettings { made.apply(settings: settings, playing: nil, pip: true) }
        engineToken += 1
        enginePaused = false
        let token = engineToken
        let events = made.events
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event, token: token)
            }
        }
        engine = made
        return made
    }

    // MARK: - Stop (`stop_current`)

    /// Sends the Stop report of the current title and stops the engine.
    /// `false` when no title was current.
    @discardableResult
    func stopCurrent() -> Bool {
        guard let s = current else { return false }
        current = nil
        engine?.stop()
        let (position, duration) = (snapshot.positionMs, snapshot.durationMs)
        snapshot.phase = .idle
        if s.started {
            report(s, .stop, .stopped, position, duration)
            forgetWhenReported(s.request.item)
        }
        wakeReportWaiters()
        return true
    }

    // MARK: - Reports (`send_report`)

    /// The desktop always reports the decided audio stream, no subtitle, the
    /// settings' volume and `muted: false`.
    func report(_ s: Current, _ kind: ReportKind, _ state: PlaybackState, _ positionMs: Int, _ durationMs: Int?) {
        guard s.settings.privacy.reportProgress else { return }
        let report = PlaybackReport(
            kind: kind,
            item: s.request.item,
            sourceID: s.decision.sourceID,
            playSessionID: s.playSessionID,
            state: state,
            positionMs: positionMs,
            durationMs: durationMs,
            delivery: s.delivery,
            audioIndex: s.decision.audioStream,
            subtitleIndex: nil,
            volume: s.settings.audio.volume,
            muted: false
        )
        reporter.send(report, to: s.provider)
    }

    /// The item's cached detail is dropped once the reports sent so far are
    /// answered: its resume point changed server-side (P4). `reported(_:)`
    /// waits for it.
    func forgetWhenReported(_ item: ItemRef) {
        let reported = reporter.pending
        let catalog = self.catalog
        nextWork += 1
        let mine = nextWork
        forgetting[item] = mine
        track { session in
            await reported?.value
            await catalog?.invalidateItem(item)
            if session.forgetting[item] == mine { session.forgetting[item] = nil }
            session.wakeReportWaiters()
        }
    }

    /// Returns once `item` is neither loading nor playing here and the Stop
    /// reports sent for it are answered, its cached detail forgotten: the
    /// server then has what this device played of it, and a fresh read
    /// shows it (`AppModel` lets the server's values win from then on, R-T13-1).
    /// Returns at once when the session has nothing pending for it, and when
    /// the calling task is cancelled (its waiter is dropped at once).
    public func reported(_ item: ItemRef) async {
        while holds(item), !Task.isCancelled {
            nextWaiter += 1
            let id = nextWaiter
            await withTaskCancellationHandler {
                await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                    if Task.isCancelled { waiter.resume() } else { reportWaiters[id] = waiter }
                }
            } onCancel: {
                Task { @MainActor in self.dropReportWaiter(id) }
            }
        }
    }

    private func dropReportWaiter(_ id: Int) {
        reportWaiters.removeValue(forKey: id)?.resume()
    }

    /// The session still has `item`: loading, playing, or its report in flight.
    private func holds(_ item: ItemRef) -> Bool {
        if forgetting[item] != nil { return true }
        if let s = current { return s.request.item == item }
        return snapshot.item == item && snapshot.phase == .loading
    }

    func wakeReportWaiters() {
        let waiters = reportWaiters
        reportWaiters = [:]
        for waiter in waiters.values { waiter.resume() }
    }

    /// Runs `body` in a task kept in `work` until it is done.
    func track(_ body: @escaping @MainActor (PlayerSession) async -> Void) {
        nextWork += 1
        let id = nextWork
        work[id] = Task { [weak self] in
            guard let self else { return }
            await body(self)
            self.work[id] = nil
        }
    }

    /// Starts the title again later (a fallback or a relaunch), unless a
    /// stop, a shutdown or another title came first: then it is dropped.
    func restartLater(_ request: PlayRequest, _ s: Current, settings: Settings? = nil, nativeFailure: DecisionReason?) {
        let mine = generation
        let (provider, requested, displayID, purpose, owner) = (s.provider, settings ?? s.requestedSettings, s.displayID, s.purpose, s.owner)
        track { session in
            guard session.generation == mine else { return }
            _ = try? await session.start(request, provider: provider, settings: requested, displayID: displayID, purpose: purpose, owner: owner, nativeFailure: nativeFailure)
        }
    }

    // MARK: - Platform hooks

    /// D12: on tvOS the window's display criteria follow the decided stream,
    /// for both engines (`nil` when *Match frame rate and dynamic range* is off).
    func setDisplayCriteria(_ decision: PlaybackDecision, source: MediaSource, settings: Settings, range: DynamicRange? = nil, frameRate: Double? = nil) {
        guard os == .tvOS, let target = displayCriteria else { return }
        var spec: NativeDisplayCriteria.Spec?
        if var video = decision.videoStream.flatMap({ i in source.video.first { $0.index == i } }) {
            if case .transcode(let codec?, _, _, _, _, _) = decision.delivery { video.codec = codec }
            // The range the engine saw, when it contradicts the server's.
            if let range, range.isHDR != video.range.isHDR { video.range = range }
            spec = NativeDisplayCriteria.spec(video: video, frameRate: frameRate, matchDisplay: settings.video.matchDisplay)
        }
        target.setDisplayCriteria(spec)
    }

    func activateAudioSession() async {
        // Already on, or being turned on by an earlier start: wait for it.
        guard !audioActive else {
            await audioTask?.value
            return
        }
        audioActive = true
        let (session, previous) = (audioSession, audioTask)
        let task = Task {
            await previous?.value
            await session.activate()
        }
        audioTask = task
        await task.value
    }

    func deactivateAudioSession() {
        guard audioActive else { return }
        audioActive = false
        let (session, previous) = (audioSession, audioTask)
        audioTask = Task {
            await previous?.value
            await session.deactivate()
        }
    }

    // MARK: - Testing

    /// Returns once relaunches, reports, cache invalidations and audio
    /// session changes started so far are done.
    func idle() async {
        while true {
            for task in Array(work.values) { await task.value }
            await reporter.idle()
            await audioTask?.value
            if work.isEmpty { return }
        }
    }
}
