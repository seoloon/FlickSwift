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
    public private(set) var snapshot = PlayerSnapshot()
    /// The engine of the current (or last) title; its layer is the picture.
    public private(set) var engine: (any PlayerEngine)?
    /// The window side of *Match frame rate and dynamic range* (tvOS, D12);
    /// the player screen binds it (`WindowDisplayCriteria`).
    @ObservationIgnored public var displayCriteria: (any DisplayCriteriaTarget)?

    @ObservationIgnored private let engines: any EngineFactory
    @ObservationIgnored private let capabilities: CapabilityManager
    @ObservationIgnored private let now: () -> Duration
    @ObservationIgnored private let os: OSKind
    @ObservationIgnored private let mpv: MPVAbilities
    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let audioSession: any PlaybackAudioSession
    @ObservationIgnored private let reporter = ProgressReporter()
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "playback")

    @ObservationIgnored private var current: Current?
    /// Bumped by every engine made: events of an engine that was replaced are dropped.
    @ObservationIgnored private var engineToken = 0
    /// Bumped by every start and stop: a start that was overtaken stops there.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pip = false
    /// The settings last given (`play`, `applySettings`), for `setPictureInPicture`.
    @ObservationIgnored private var lastSettings: Settings?
    @ObservationIgnored private var audioActive = false
    @ObservationIgnored private var audioTask: Task<Void, Never>?
    /// Relaunches and cache invalidations in flight (`idle`).
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    /// Engine events handled so far, from any engine (tests wait on it).
    @ObservationIgnored private(set) var handledEvents = 0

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
    @discardableResult
    public func play(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose = .local) async throws(FlickError) -> PlaybackDecision {
        try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose)
    }

    /// Restarts the current title where it is with new settings (a quality
    /// change from the player menu), keeping version and tracks (`player_reload`).
    @discardableResult
    public func reload(settings: Settings) async throws(FlickError) -> PlaybackDecision {
        guard let s = current, let request = resumeRequest() else { throw Self.nothingPlaying }
        return try await start(request, provider: s.provider, settings: settings, displayID: s.displayID, purpose: s.purpose)
    }

    /// Relaunches the current title at the same position and on the same
    /// tracks for another purpose (Picture in Picture, AirPlay, back to
    /// local), on a new engine when the decision asks for one.
    @discardableResult
    public func switchPurpose(_ purpose: PlaybackPurpose) async throws(FlickError) -> PlaybackDecision {
        guard let s = current, let request = resumeRequest() else { throw Self.nothingPlaying }
        return try await start(request, provider: s.provider, settings: s.requestedSettings, displayID: s.displayID, purpose: purpose)
    }

    /// A command for the engine (`player_command`). `.stop` stops the title
    /// and sends its Stop report. A subtitle the system player cannot show
    /// (PGS, ASS…) relaunches the title on mpv at the same position.
    public func command(_ command: PlayerCommand) throws(FlickError) {
        guard let engine else { throw .playback(FlickCode.plrNotRunning.tag("The video engine is not running. Restart Flick.")) }
        switch command {
        case .stop:
            stop()
            return
        case let .selectTrack(.sub, engineID?) where engine.kind == .native:
            if let s = current, let index = subtitleRefusedByNative(engineID, s) {
                relaunch(s, subtitle: index)
                return
            }
        default:
            break
        }
        try engine.send(command)
    }

    /// The request that restarts the current title where it is, on the same
    /// version and tracks; `nil` when nothing plays. Port of `resume_request`
    /// and `current_tracks`: in Direct Play, the tracks picked in the engine
    /// come back in provider numbering (container index, or the URL of an
    /// external subtitle); a server stream only holds the requested tracks.
    /// Before the title started, the position is the requested start; a
    /// preroll stays silent.
    public func resumeRequest() -> PlayRequest? {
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
            silent: s.request.silent
        )
    }

    /// Settings that change while playing (styles, hwdec, volume…). While a
    /// title plays, its volume and audio filters stay the session's.
    public func applySettings(_ settings: Settings) {
        lastSettings = settings
        engine?.apply(settings: settings, playing: current?.decision.audio, pip: pip)
    }

    /// Picture in Picture: the picture is a fraction of the screen, so
    /// subtitles are enlarged (`MPVOptions.pipSubtitleScale`).
    public func setPictureInPicture(_ on: Bool) {
        pip = on
        guard let settings = lastSettings else { return }
        engine?.apply(settings: settings, playing: current?.decision.audio, pip: on)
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
    }

    /// Stops playback, sends the final report and releases the engine.
    public func shutdown() {
        stop()
        engine?.shutdown()
        engine = nil
    }

    // MARK: - Start (`start` / `negotiate_and_load`)

    private static var nothingPlaying: FlickError { .invalid(FlickCode.playNothing.tag("Nothing is playing.")) }

    /// An error as the player screen shows it: the desktop's `"{e} ({code})"`,
    /// with any credential a server quoted masked.
    private static func shown(_ error: FlickError) -> String {
        Redact.tokens("\(error.message) (\(error.code))")
    }

    private func start(
        _ request: PlayRequest,
        provider: any PlaybackProvider,
        settings requested: Settings,
        displayID: String?,
        purpose: PlaybackPurpose,
        nativeFailure: DecisionReason? = nil
    ) async throws(FlickError) -> PlaybackDecision {
        stopCurrent()
        generation += 1
        let mine = generation
        lastSettings = requested
        snapshot.phase = .loading
        snapshot.item = request.item
        snapshot.error = nil
        snapshot.positionMs = 0
        snapshot.durationMs = nil
        snapshot.bufferedMs = nil
        snapshot.volume = Double(requested.audio.volume)
        snapshot.muted = false
        do throws(FlickError) {
            return try await negotiateAndLoad(request, provider: provider, settings: requested, displayID: displayID, purpose: purpose, nativeFailure: nativeFailure, generation: mine)
        } catch {
            guard mine == generation else { throw error }
            snapshot.phase = .error
            snapshot.error = Self.shown(error)
            log.error("playback could not start: \(Redact.tokens(error.message), privacy: .public) (\(error.code, privacy: .public))")
            throw error
        }
    }

    private func negotiateAndLoad(
        _ request: PlayRequest,
        provider: any PlaybackProvider,
        settings requested: Settings,
        displayID: String?,
        purpose: PlaybackPurpose,
        nativeFailure: DecisionReason?,
        generation mine: Int
    ) async throws(FlickError) -> PlaybackDecision {
        var settings = requested
        if request.silent { settings.privacy.reportProgress = false }
        let caps = await capabilityReport()
        try stillCurrent(mine)
        let profile = ClientProfiles.make(caps: caps, settings: settings)
        let info = try await Self.flick { try await provider.playbackInfo(request.item, profile: profile) }
        try stillCurrent(mine)
        let found: SourceOffer? =
            if let id = request.sourceID { info.offers.first { $0.source.id == id } } else { info.offers.first }
        guard let offer = found else {
            throw .playback(FlickCode.playNoVersion.tag("The server returned no playable version of this title."))
        }

        let originalLanguage = await OriginalLanguage.of(request.item, provider: provider)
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
            offer: offer,
            playSessionID: info.playSessionID,
            decision: decision,
            target: target,
            display: display,
            device: device,
            sourceAudioChannels: audioStream?.channels ?? 2,
            spatialAudio: audioStream?.spatial != nil,
            startMs: startMs,
            isNativeFallback: nativeFailure != nil,
            lastReport: now()
        )
        return decision
    }

    private func stillCurrent(_ mine: Int) throws(FlickError) {
        guard mine == generation else {
            throw .playback(FlickCode.playOther.tag("This playback was stopped or replaced before it started."))
        }
    }

    /// The cached report, probed again once when it has no display (the
    /// first probe can run before any window scene is connected).
    private func capabilityReport() async -> CapabilityReport {
        let report = await capabilities.report()
        guard report.displays.isEmpty else { return report }
        return await capabilities.refresh()
    }

    private static func flick<T: Sendable>(_ body: () async throws -> T) async throws(FlickError) -> T {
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
    private func ensureEngine(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine {
        if let engine, engine.kind == kind { return engine }
        if let old = engine {
            engine = nil
            old.stop()
            old.shutdown()
        }
        let made = try engines.make(kind)
        if pip, let settings = lastSettings { made.apply(settings: settings, playing: nil, pip: true) }
        engineToken += 1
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
    private func stopCurrent() -> Bool {
        guard let s = current else { return false }
        current = nil
        engine?.stop()
        let (position, duration) = (snapshot.positionMs, snapshot.durationMs)
        snapshot.phase = .idle
        if s.started {
            report(s, .stop, .stopped, position, duration)
            forgetWhenReported(s.request.item)
        }
        return true
    }

    // MARK: - Events (`handle`)

    private func handle(_ event: EngineEvent, token: Int) {
        defer { handledEvents += 1 }
        // An engine that was replaced, or no title (stopped, or ended: mpv's
        // `keep-open` pause after the end belongs to none).
        guard token == engineToken, let engine, let s = current else { return }
        switch event {
        case .position(let ms):
            // After an error the last known position stands (Stop report, resume).
            guard snapshot.phase != .error else { return }
            snapshot.positionMs = ms
            if s.started && snapshot.phase == .playing && now() - s.lastReport >= .seconds(max(s.settings.playback.reportIntervalSecs, 5)) {
                s.lastReport = now()
                report(s, .progress, .playing, snapshot.positionMs, snapshot.durationMs)
            }
        case .duration(let ms):
            snapshot.durationMs = ms
        case .buffered(let ms):
            snapshot.bufferedMs = ms
        case .volume(let volume):
            snapshot.volume = volume
        case .muted(let muted):
            snapshot.muted = muted
        case .paused(let paused):
            phaseChanged(pause: true, paused, s)
        case .buffering(let buffering):
            phaseChanged(pause: false, buffering, s)
        case .endReached:
            snapshot.phase = .ended
            current = nil
            report(s, .stop, .stopped, snapshot.durationMs ?? snapshot.positionMs, snapshot.durationMs)
            forgetWhenReported(s.request.item)
        case .tracks(let tracks):
            snapshot.tracks = tracks
            applyTrackSelection(s, engine, tracks)
        case .chapters(let chapters):
            snapshot.chapters = chapters
        case .fileLoaded:
            // The engine adds the external subtitles now (`sub-add`); the
            // tracks are applied from the track list that follows.
            s.fileLoaded = true
        case .playbackRestart:
            guard !s.started else { return }
            s.started = true
            s.lastReport = now()
            // A title always starts playing. The previous one ending (a short
            // preroll) makes mpv pause for `keep-open`, which can land after
            // the unpause done before `loadfile`.
            var paused = snapshot.phase == .paused
            if paused {
                do {
                    try engine.send(.setPause(false))
                    paused = false
                } catch {
                    log.warning("unpause at start: \(Redact.tokens(error.message), privacy: .public)")
                }
            }
            snapshot.phase = paused ? .paused : .playing
            report(s, .start, .playing, snapshot.positionMs, snapshot.durationMs)
        case .videoReconfig(let gamma):
            reconcileVideo(gamma, s, engine)
        case .hwdec(let decoder):
            guard !s.hwdecChecked else { return }
            s.hwdecChecked = true
            guard let reason = Reconcile.hwdec(decision: s.decision, current: decoder) else { return }
            s.decision.reasons.append(reason)
            s.decision.hardwareDecode = false
            snapshot.decision = s.decision
        case .audioOutputFailed(let message):
            guard !s.audioFallbackDone, let reason = Reconcile.bitstreamFailed(decision: s.decision) else { return }
            s.audioFallbackDone = true
            log.warning("\(Redact.tokens(message), privacy: .public); falling back to PCM")
            engine.fallBackToPCM(exclusive: s.settings.audio.exclusive)
            let outputChannels = s.device?.channels ?? 2
            s.decision.audio = .pcm(sourceChannels: s.sourceAudioChannels, outputChannels: outputChannels, downmix: s.sourceAudioChannels > outputChannels, spatialLost: s.spatialAudio)
            s.decision.reasons.append(reason)
            snapshot.decision = s.decision
            snapshot.appliedOptions = engine.appliedOptions
        case .endFileError(let why):
            let why = why.map(Redact.tokens)
            if engine.kind == .native && !s.isNativeFallback && !s.nativeFailureHandled {
                s.nativeFailureHandled = true
                fallBackToMPV(s, why: why)
                return
            }
            let text =
                if let why {
                    "Flick's video engine could not play this file (\(why)). Try another version of the title, or allow server transcoding in Settings › Playback."
                } else {
                    "Flick's video engine could not play this file. Try another version of the title."
                }
            let message = FlickCode.plrMedia.suffix(text)
            snapshot.phase = .error
            snapshot.error = message
            log.error("\(message, privacy: .public)")
        case .shutdown:
            break
        }
    }

    /// `pause` / `paused-for-cache`: the phase, and a progress report at once
    /// when the pause changes it.
    private func phaseChanged(pause: Bool, _ on: Bool, _ s: Current) {
        // An error stands until the next title or the stop.
        guard snapshot.phase != .error else { return }
        let previous = snapshot.phase
        if on {
            snapshot.phase = pause ? .paused : .buffering
        } else if s.started {
            snapshot.phase = .playing
        }
        if pause && previous != snapshot.phase && s.started {
            s.lastReport = now()
            report(s, .progress, on ? .paused : .playing, snapshot.positionMs, snapshot.durationMs)
        }
    }

    /// The decided streams, by container index (`ff-index`) or by the URL of
    /// an external subtitle; once per file, from the first track list after
    /// `fileLoaded`. An external subtitle the engine adds after that list is
    /// selected when a later list shows its URL.
    private func applyTrackSelection(_ s: Current, _ engine: any PlayerEngine, _ tracks: [Track]) {
        guard s.fileLoaded else { return }
        func select(_ kind: TrackType, _ id: Int?) {
            do {
                try engine.send(.selectTrack(kind, engineID: id))
            } catch {
                log.warning("track selection: \(Redact.tokens(error.message), privacy: .public)")
            }
        }
        if s.tracksApplied {
            if let url = s.pendingExternalSubtitle, let id = MPVTracks.engineID(in: tracks, kind: .sub, streamIndex: nil, externalURL: url) {
                s.pendingExternalSubtitle = nil
                select(.sub, id)
            }
            return
        }
        s.tracksApplied = true
        if let id = MPVTracks.engineID(in: tracks, kind: .video, streamIndex: s.decision.videoStream, externalURL: nil) { select(.video, id) }
        if let id = MPVTracks.engineID(in: tracks, kind: .audio, streamIndex: s.decision.audioStream, externalURL: nil) { select(.audio, id) }
        switch s.decision.subtitles {
        case .local(let index, _):
            let external = s.target.externalSubtitles.first { $0.streamIndex == index }?.url.absoluteString
            if let id = MPVTracks.engineID(in: tracks, kind: .sub, streamIndex: index, externalURL: external) {
                select(.sub, id)
            } else if let external {
                s.pendingExternalSubtitle = external
            } else {
                log.warning("decided subtitle \(index) not found in the engine's track list")
            }
        case .burnIn, .none:
            // Burned in or none: the engine must not pick one by itself.
            select(.sub, nil)
        }
    }

    /// `Reconcile.video` once per file. On mpv the corrected output is set
    /// live, or the title reloads at the same position where the colourspace
    /// hint cannot change while playing; AVPlayer follows the stream itself.
    private func reconcileVideo(_ gamma: String, _ s: Current, _ engine: any PlayerEngine) {
        guard !s.videoReconciled else { return }
        s.videoReconciled = true
        // The engine's measured frame rate wins over the server's (tvOS criteria).
        let serverRate = s.decision.videoStream.flatMap { i in s.offer.source.video.first { $0.index == i } }?.frameRate
        let measuredRate = os == .tvOS ? engine.stats().containerFPS.flatMap { abs($0 - (serverRate ?? 0)) > 0.01 ? $0 : nil } : nil
        guard let corrected = Reconcile.video(decision: s.decision, observedGamma: gamma, display: s.display, settings: s.settings) else {
            if measuredRate != nil { setDisplayCriteria(s.decision, source: s.offer.source, settings: s.settings, frameRate: measuredRate) }
            return
        }
        var plan = corrected.0
        let reason = corrected.1
        // D5: what mpv cannot output here is tone-mapped, as `decide` does.
        if engine.kind == .mpv, case .hdrPassthrough = plan, !mpv.hdrOutput {
            plan = .toneMapToSDR(reason: "mpv cannot output HDR on this device")
        }
        log.warning("\(reason.message, privacy: .public)")
        let before = s.decision.video
        s.decision.video = plan
        s.decision.reasons.append(reason)
        snapshot.decision = s.decision
        let range: DynamicRange = Reconcile.isHDRTransfer(gamma) ? (gamma == "hlg" ? .hlg : .hdr10) : .sdr
        setDisplayCriteria(s.decision, source: s.offer.source, settings: s.settings, range: range, frameRate: measuredRate)

        guard engine.kind == .mpv else { return }
        let old = MPVOptions.videoTarget(before, display: s.display)
        let new = MPVOptions.videoTarget(plan, display: s.display)
        guard !old.elementsEqual(new, by: { $0.0 == $1.0 && $0.1 == $1.1 }) else { return }
        if mpv.colorspaceHintAtRuntime {
            engine.correctVideoOutput(plan, display: s.display)
            snapshot.appliedOptions = engine.appliedOptions
        } else {
            reloadInPlace(s, engine)
        }
    }

    /// Opens the same stream again on the same engine at the same position
    /// with the corrected decision; the report session goes on.
    private func reloadInPlace(_ s: Current, _ engine: any PlayerEngine) {
        s.fileLoaded = false
        s.tracksApplied = false
        s.pendingExternalSubtitle = nil
        let at = s.started ? snapshot.positionMs : s.startMs
        do {
            try engine.load(EngineLoad(target: s.target, startMs: at, decision: s.decision, settings: s.settings, display: s.display, device: s.device, source: s.offer.source))
            snapshot.appliedOptions = engine.appliedOptions
        } catch {
            snapshot.phase = .error
            snapshot.error = Self.shown(error)
        }
    }

    // MARK: - System player fallbacks

    /// AVPlayer failed while playing: the decision is made again once, with
    /// *Always mpv*, at the last position, with the reason `native-failed`.
    private func fallBackToMPV(_ s: Current, why: String?) {
        guard let request = resumeRequest() else { return }
        let text = why.map { "The system player could not play this file (\($0)); playing it with mpv" } ?? "The system player could not play this file; playing it with mpv"
        let reason = DecisionReason(code: ReasonCode.nativeFailed, severity: .degraded, message: FlickCode.plrNative.suffix(text))
        log.warning("\(reason.message, privacy: .public)")
        let (provider, settings, displayID, purpose) = (s.provider, s.requestedSettings, s.displayID, s.purpose)
        work.append(Task { [weak self] in
            _ = try? await self?.start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, nativeFailure: reason)
        })
    }

    /// The stream index of a subtitle picked on the system player that it
    /// cannot show (`NativeEligibility`), `nil` when it can.
    private func subtitleRefusedByNative(_ engineID: Int, _ s: Current) -> Int? {
        guard let track = snapshot.tracks.first(where: { $0.kind == .sub && $0.engineID == engineID }), let index = track.streamIndex else { return nil }
        var picked = s.decision
        picked.subtitles = .local(index: index, external: false)
        guard case .failure = NativeEligibility.check(source: s.offer.source, decision: picked) else { return nil }
        return index
    }

    /// The title again, with that subtitle, at the same position: the
    /// decision then puts it on mpv (`engine-native-ineligible`).
    private func relaunch(_ s: Current, subtitle index: Int) {
        guard var request = resumeRequest() else { return }
        request.subtitle = .index(index)
        let (provider, settings, displayID, purpose) = (s.provider, s.requestedSettings, s.displayID, s.purpose)
        work.append(Task { [weak self] in
            _ = try? await self?.start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose)
        })
    }

    // MARK: - Reports (`send_report`)

    /// The desktop always reports the decided audio stream, no subtitle, the
    /// settings' volume and `muted: false`.
    private func report(_ s: Current, _ kind: ReportKind, _ state: PlaybackState, _ positionMs: Int, _ durationMs: Int?) {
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
    /// answered: its resume point changed server-side (P4).
    private func forgetWhenReported(_ item: ItemRef) {
        guard let catalog else { return }
        let reported = reporter.pending
        work.append(Task {
            await reported?.value
            await catalog.invalidateItem(item)
        })
    }

    // MARK: - Platform hooks

    /// D12: on tvOS the window's display criteria follow the decided stream,
    /// for both engines (`nil` when *Match frame rate and dynamic range* is off).
    private func setDisplayCriteria(_ decision: PlaybackDecision, source: MediaSource, settings: Settings, range: DynamicRange? = nil, frameRate: Double? = nil) {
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

    private func activateAudioSession() async {
        guard !audioActive else { return }
        audioActive = true
        let (session, previous) = (audioSession, audioTask)
        let task = Task {
            await previous?.value
            await session.activate()
        }
        audioTask = task
        await task.value
    }

    private func deactivateAudioSession() {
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
            let pending = work
            work = []
            for task in pending { await task.value }
            await reporter.idle()
            await audioTask?.value
            if work.isEmpty { return }
        }
    }
}

/// The title being played: the desktop's `Session`.
@MainActor
private final class Current {
    let provider: any PlaybackProvider
    let request: PlayRequest
    /// The settings as given; `settings` is what plays (a silent request
    /// does not report).
    let requestedSettings: Settings
    let settings: Settings
    let displayID: String?
    let purpose: PlaybackPurpose
    let offer: SourceOffer
    let playSessionID: String?
    var decision: PlaybackDecision
    let delivery: DeliveryKind
    let target: StreamTarget
    let display: DisplayCapabilities?
    let device: AudioDevice?
    let sourceAudioChannels: Int
    let spatialAudio: Bool
    let startMs: Int
    /// This title is the mpv relaunch of a system player failure.
    let isNativeFallback: Bool

    var started = false
    var fileLoaded = false
    var tracksApplied = false
    var pendingExternalSubtitle: String?
    var videoReconciled = false
    var hwdecChecked = false
    var audioFallbackDone = false
    var nativeFailureHandled = false
    var lastReport: Duration

    init(provider: any PlaybackProvider, request: PlayRequest, requestedSettings: Settings, settings: Settings, displayID: String?, purpose: PlaybackPurpose, offer: SourceOffer, playSessionID: String?, decision: PlaybackDecision, target: StreamTarget, display: DisplayCapabilities?, device: AudioDevice?, sourceAudioChannels: Int, spatialAudio: Bool, startMs: Int, isNativeFallback: Bool, lastReport: Duration) {
        self.provider = provider
        self.request = request
        self.requestedSettings = requestedSettings
        self.settings = settings
        self.displayID = displayID
        self.purpose = purpose
        self.offer = offer
        self.playSessionID = playSessionID
        self.decision = decision
        self.delivery =
            switch decision.delivery {
            case .direct: .directPlay
            case .remux: .directStream
            case .transcode: .transcode
            }
        self.target = target
        self.display = display
        self.device = device
        self.sourceAudioChannels = sourceAudioChannels
        self.spatialAudio = spatialAudio
        self.startMs = startMs
        self.isNativeFallback = isNativeFallback
        self.lastReport = lastReport
    }
}
