import Foundation
import Observation
import os
import FlickCore
import FlickNet
import FlickPlayback
import FlickCapabilities
import FlickCatalog

// Engine events of `PlayerSession`: port of `handle` and
// `apply_track_selection` in `DESK/crates/player/src/session.rs`, with the
// runtime reconciliation and the system player fallbacks.
extension PlayerSession {
    // MARK: - Events (`handle`)

    func handle(_ event: EngineEvent, token: Int) {
        defer { handledEvents += 1 }
        // An engine that was replaced: nothing it says counts any more.
        guard token == engineToken, let engine else { return }
        // Engine-wide state, title or not (desktop session.rs:392-399).
        switch event {
        case .volume(let volume):
            snapshot.volume = volume
            return
        case .muted(let muted):
            snapshot.muted = muted
            return
        case .paused(let paused):
            enginePaused = paused
        default:
            break
        }
        // Title events need a title (stopped, or ended: mpv's `keep-open`
        // pause after the end belongs to none, so the phase stays `ended`).
        guard let s = current else { return }
        switch event {
        case .position(let ms):
            // After an error the last known position stands (Stop report, resume).
            guard snapshot.phase != .error else { return }
            // One snapshot change for the position and the buffered end it carries.
            var next = snapshot
            next.positionMs = ms
            if let buffered = pendingBufferedMs {
                next.bufferedMs = buffered
                pendingBufferedMs = nil
            }
            snapshot = next
            if s.started && snapshot.phase == .playing && now() - s.lastReport >= .seconds(max(s.settings.playback.reportIntervalSecs, 5)) {
                s.lastReport = now()
                report(s, .progress, .playing, snapshot.positionMs, snapshot.durationMs)
            }
        case .duration(let ms):
            snapshot.durationMs = ms
        case .buffered(let ms):
            // While playing a position follows within 250 ms and carries it;
            // paused or stalled, no position comes, so it shows at once.
            if snapshot.phase == .playing {
                pendingBufferedMs = ms
            } else {
                pendingBufferedMs = nil
                snapshot.bufferedMs = ms
            }
        case .volume, .muted:
            break
        case .paused(let paused):
            let wasPlaying = snapshot.phase == .playing
            let asked = pauseAsked == paused
            pauseAsked = nil
            phaseChanged(pause: true, paused, s)
            applyPendingBuffered()
            if paused, wasPlaying, s.started, !asked { onExternalPause?() }
        case .buffering(let buffering):
            phaseChanged(pause: false, buffering, s)
            applyPendingBuffered()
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
            // the unpause done before `loadfile`. What the engine said, not the
            // phase (the desktop reads mpv's `pause`).
            // A paused title moved to another purpose (`startPaused`) stays paused.
            var paused = enginePaused
            if paused != s.request.startPaused {
                do {
                    try engine.send(.setPause(s.request.startPaused))
                    paused = s.request.startPaused
                    enginePaused = paused
                } catch {
                    log.warning("pause at start: \(Redact.tokens(error.message), privacy: .public)")
                }
            }
            snapshot.phase = paused ? .paused : .playing
            report(s, .start, paused ? .paused : .playing, snapshot.positionMs, snapshot.durationMs)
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
            // Once per title; AirPlay keeps the system player even with
            // *Always mpv* (D4), so there is nothing to fall back to.
            if engine.kind == .native && !s.isNativeFallback && s.purpose != .airPlay {
                if !s.nativeFailureHandled {
                    s.nativeFailureHandled = true
                    fallBackToMPV(s, why: why)
                }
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

    /// The buffered end held back while playing (`pendingBufferedMs`), now.
    func applyPendingBuffered() {
        guard let ms = pendingBufferedMs else { return }
        pendingBufferedMs = nil
        snapshot.bufferedMs = ms
    }

    /// `pause` / `paused-for-cache`: the phase, and a progress report at once
    /// when the pause changes it.
    func phaseChanged(pause: Bool, _ on: Bool, _ s: Current) {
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
    func applyTrackSelection(_ s: Current, _ engine: any PlayerEngine, _ tracks: [Track]) {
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
    func reconcileVideo(_ gamma: String, _ s: Current, _ engine: any PlayerEngine) {
        guard !s.videoReconciled else { return }
        s.videoReconciled = true
        // The engine's measured frame rate wins over the server's (tvOS
        // criteria). AVPlayer has it at its first `videoReconfig`; mpv's
        // `stats()` answers from a cache one read late (R-T10-1), so here it
        // is nil and the criteria keep the server's `video.frameRate`
        // (`NativeDisplayCriteria.spec` falls back to it).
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
    func reloadInPlace(_ s: Current, _ engine: any PlayerEngine) {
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
    /// The reason stays with the title through reloads and purpose switches.
    func fallBackToMPV(_ s: Current, why: String?) {
        guard let request = resumeRequest() else { return }
        let text = why.map { "The system player could not play this file (\($0)); playing it with mpv" } ?? "The system player could not play this file; playing it with mpv"
        let reason = DecisionReason(code: ReasonCode.nativeFailed, severity: .degraded, message: FlickCode.plrNative.suffix(text))
        log.warning("\(reason.message, privacy: .public)")
        restartLater(request, s, nativeFailure: reason)
    }

    /// Whether the system player cannot show that subtitle of the decided
    /// source (`NativeEligibility`, with the stream's own `external` flag).
    func nativeRefuses(subtitle index: Int, _ s: Current) -> Bool {
        let stream = s.offer.source.subtitles.first { $0.index == index }
        var picked = s.decision
        picked.subtitles = .local(index: index, external: stream?.external ?? false)
        if case .failure = NativeEligibility.check(source: s.offer.source, decision: picked) { return true }
        return false
    }

    /// The title again, with that subtitle, at the same position: on the
    /// system player the decision then puts it on mpv (`engine-native-ineligible`).
    func relaunch(_ s: Current, subtitle index: Int) {
        guard var request = resumeRequest() else { return }
        request.subtitle = .index(index)
        restartLater(request, s, nativeFailure: s.nativeFailure)
    }
}
