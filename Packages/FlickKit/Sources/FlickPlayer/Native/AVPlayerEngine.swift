import AVFoundation
import AVKit
import QuartzCore
import os
import FlickCore
import FlickNet

/// The system player (`EngineKind.native`) behind the engine contract.
///
/// ## Streams and auth
/// AVPlayer cannot send HTTP headers, so it opens `StreamTarget.tokenizedURL`
/// (D6). External subtitle files are never side-loaded: a title with a chosen
/// external file stays on mpv (D3); any that arrive are ignored (logged by
/// count, never by URL).
///
/// ## Events (`EngineEvent`)
/// - `AVPlayerItem.status` `.readyToPlay` → `fileLoaded`, `duration`, then
///   the seek to `startMs` before playing → `playbackRestart`; the asset's
///   media selection groups → `tracks` (D22), its chapters → `chapters`, the
///   video track's transfer function → `videoReconfig(gamma:)`. On HLS the
///   video track appears later: `tracks` / `presentationSize` changes read
///   the format again until it is known, then `videoReconfig` and `tracks`.
/// - `.failed`, `failedToPlayToEndTime` → `endFileError` (redacted);
///   `didPlayToEndTime` → `endReached`.
/// - `timeControlStatus` → `paused` / `buffering` (waiting for data,
///   `toMinimizeStalls`); a pause at the duration is the end.
/// - The periodic time observer (250 ms) → `position`, and the live timing;
///   `loadedTimeRanges` → `buffered` (end of the range being played).
/// - `mediaSelectionDidChange` → `tracks`; `volume` / `isMuted` → `volume`
///   (0…100) / `muted`.
///
/// Every AVFoundation callback hops to the main actor; one from a title that
/// has been stopped or replaced is dropped, and nothing is emitted after
/// `shutdown`.
///
/// ## Limits of the system player
/// The volume stops at 1.0 (100, D14: no boost, no bitstream choice);
/// subtitle and audio delays are unsupported; text styles are best effort
/// (D15, `NativeTextStyle`). The AVAudioSession is the session's (Task 12).
@MainActor
public final class AVPlayerEngine: PlayerEngine {
    public let kind = EngineKind.native
    public let events: AsyncStream<EngineEvent>
    public let player: AVPlayer
    public let playerLayer: AVPlayerLayer
    public var videoLayer: CALayer { playerLayer }
    public let pictureInPicture: PictureInPictureSource?

    /// The interval of the periodic time observer (the desktop's `POSITION_INTERVAL`).
    static let positionInterval = CMTime(value: 1, timescale: 4)
    /// The same 250 ms in wall time, for the events the session receives.
    static let throttle = Duration.milliseconds(250)
    /// Positions closer than this in wall time are dropped: a tick that
    /// comes a little early at 1× still passes, 8× is held to ~4 per second.
    static let minimumGap = Duration.milliseconds(200)

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let log = Logger(subsystem: "com.seoloon.flick", category: "avplayer")
    private var running = true
    private var title: NativeTitle?
    private var settings: Settings
    private var pip = false
    private var playerObservations: [NSKeyValueObservation] = []
    private var timeObserver: Any?
    private var lastVolume: Double?
    private var lastMuted: Bool?
    /// Reads the video format of an item; tests replace it to play the HLS
    /// case, where the format appears only after `readyToPlay`.
    var videoProbe: NativeMedia.VideoProbe = { await NativeMedia.video($0, item: $1) }

    /// `player`: the AVPlayer to play on. On macOS the app passes its one
    /// routed player (`AirPlayHost.player`), so an AirPlay route chosen in
    /// the picker stays through a relaunch; one engine uses it at a time
    /// (the session shuts the last one down first).
    public init(settings: Settings, player: AVPlayer = AVPlayer()) {
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
        self.settings = settings
        self.player = player
        player.allowsExternalPlayback = true
        // The decision picks the tracks, not the system's language preferences.
        player.appliesMediaSelectionCriteriaAutomatically = false
        player.volume = Self.playerVolume(Double(settings.audio.volume))
        // A player shared with an earlier engine (macOS) keeps nothing of it.
        player.isMuted = false
        player.defaultRate = 1
        player.rate = 0
        playerLayer = AVPlayerLayer(player: player)
        pictureInPicture = PictureInPictureSource(AVPictureInPictureController.ContentSource(playerLayer: playerLayer))
        observePlayer()
    }

    isolated deinit {
        teardown()
    }

    // MARK: - PlayerEngine

    public func load(_ load: EngineLoad) throws(FlickError) {
        try ensureRunning()
        closeTitle()
        if !load.target.externalSubtitles.isEmpty {
            log.notice("ignoring \(load.target.externalSubtitles.count, privacy: .public) external subtitle file(s): the system player does not side-load them")
        }
        let asset = AVURLAsset(url: load.target.tokenizedURL)
        // "Accept self-signed certificates": AVFoundation asks the asset's
        // resource loader about a server's certificate (mpv has its own option).
        let trust = load.settings.network.allowInvalidCertificates ? SelfSignedLoader(trust: TrustPolicy(trustAnyServer: true)) : nil
        if let trust { asset.resourceLoader.setDelegate(trust, queue: SelfSignedLoader.queue) }
        let item = AVPlayerItem(asset: asset)
        item.textStyleRules = NativeTextStyle.rules(load.settings.subtitles, pip: pip)
        settings = load.settings
        let title = NativeTitle(asset: asset, item: item, load: load)
        title.trust = trust
        self.title = title
        observe(title)
        player.pause()
        player.replaceCurrentItem(with: item)
        emit(.paused(false))
        emit(.buffering(false))
    }

    /// The desktop's bounds, with the system player's ceiling: volume
    /// 0…100 (1.0, D14), speed 0.25…4. A value that is not a number throws.
    public func send(_ command: PlayerCommand) throws(FlickError) {
        if case .stop = command {
            stop()
            return
        }
        try ensureRunning()
        switch command {
        case .setPause(let paused): setPause(paused)
        case .togglePause: setPause(title.map { $0.wantsPlay } ?? false)
        case .seekAbsolute(let ms): seek(to: ms, exact: true)
        case .seekRelative(let ms):
            // From where the player is now, not from the last 250 ms tick.
            guard let title else { return }
            seek(to: (Self.ms(player.currentTime()) ?? title.positionMs) + ms, exact: false)
        case .setVolume(let volume):
            player.volume = Self.playerVolume(try Self.finite(volume, "volume"))
            volumeChanged()
        case .setMute(let muted):
            player.isMuted = muted
            volumeChanged()
        case let .selectTrack(kind, engineID): select(kind, engineID: engineID)
        case .setSpeed(let speed):
            let rate = Float(min(max(try Self.finite(speed, "speed"), 0.25), 4))
            player.defaultRate = rate
            if player.rate != 0 { player.rate = rate }
        case .setSubtitleDelay:
            throw .unsupported(FlickCode.plrCommand.tag("Subtitle delay is not available with the system player."))
        case .setAudioDelay:
            throw .unsupported(FlickCode.plrCommand.tag("Audio delay is not available with the system player."))
        case .setFill(let fill): playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        case .stop: return
        }
    }

    /// Text styles for the current and next titles; the settings' volume
    /// only when nothing plays (the session owns it during playback).
    public func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool) {
        guard running else { return }
        self.settings = settings
        self.pip = pip
        title?.item.textStyleRules = NativeTextStyle.rules(settings.subtitles, pip: pip)
        if playing == nil { player.volume = Self.playerVolume(Double(settings.audio.volume)) }
    }

    /// The system player takes no engine options.
    public var appliedOptions: [AppliedOption] { [] }

    /// AVPlayer outputs what the stream signals (HDR included): a corrected
    /// plan needs nothing from it.
    public func correctVideoOutput(_ plan: VideoOutputPlan, display: DisplayCapabilities?) {}

    /// The system player never bitstreams (D14): nothing to fall back from.
    public func fallBackToPCM(exclusive: Bool) {}

    public func stats() -> LiveStats {
        guard let title, title.ready else { return LiveStats() }
        var stats = LiveStats()
        let size = title.item.presentationSize
        stats.videoIn = VideoParams(
            width: size.width > 0 ? Int(size.width) : nil,
            height: size.height > 0 ? Int(size.height) : nil,
            primaries: title.video?.primaries,
            gamma: title.video?.gamma
        )
        stats.audioIn = title.audioIn
        stats.containerFPS = title.video?.frameRate
        if let event = title.item.accessLog()?.events.last {
            if event.numberOfDroppedVideoFrames >= 0 { stats.droppedFrames = event.numberOfDroppedVideoFrames }
            // The variant's declared bitrate (the whole stream, video and audio).
            if event.indicatedBitrate > 0 { stats.videoBitrate = event.indicatedBitrate }
        }
        (stats.currentAO, stats.audioOut) = Self.audioRoute(player)
        return stats
    }

    /// Where the sound goes: the route's outputs and their format (iOS,
    /// tvOS); on macOS, the chosen device when it is not the system's.
    private static func audioRoute(_ player: AVPlayer) -> (String?, AudioParams?) {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let name = outputs.isEmpty ? nil : outputs.map { "\($0.portName) (\($0.portType.rawValue))" }.joined(separator: ", ")
        let params = AudioParams(channels: NativeMedia.layout(session.outputNumberOfChannels), sampleRate: session.sampleRate > 0 ? Int(session.sampleRate) : nil)
        return (name, params)
        #else
        return (player.audioOutputDeviceUniqueID, nil)
        #endif
    }

    public func liveTiming() -> LiveTiming? {
        guard let title, title.ready else { return nil }
        return LiveTiming(
            positionSecs: Double(title.positionMs) / 1000,
            speed: Double(player.defaultRate),
            paused: !title.wantsPlay || title.ended,
            // Not advancing: before the first start, during a seek, or while
            // AVPlayer waits (stall or rate evaluation), so a consumer does not
            // extrapolate the position.
            buffering: title.buffering || !title.started || title.seeking || player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
            capturedAt: title.capturedAt
        )
    }

    public func stop() {
        guard running else { return }
        closeTitle()
    }

    public func shutdown() {
        guard running else { return }
        teardown()
    }

    // MARK: - Commands

    /// After the end, unpausing does nothing, as on mpv (`keep-open=yes`
    /// holds the last frame paused at EOF): the title plays again after a seek.
    private func setPause(_ paused: Bool) {
        guard let title else { return }
        if !paused && title.ended { return }
        title.wantsPlay = !paused
        if paused {
            player.pause()
        } else if title.started {
            player.play()
        }
        emit(.paused(paused))
    }

    private func seek(to ms: Int, exact: Bool) {
        guard let title, title.ready else { return }
        var target = max(ms, 0)
        if let duration = title.durationMs { target = min(target, duration) }
        title.ended = false
        title.seeking = true
        title.seeks += 1
        let seekID = title.seeks
        let time = CMTime(value: CMTimeValue(target), timescale: 1000)
        let tolerance = exact ? CMTime.zero : CMTime.positiveInfinity
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self, weak title] finished in
            Self.onMain { self?.seekFinished(title, seekID: seekID, finished: finished) }
        }
    }

    /// A seek replaced by a newer one is ignored. One that did not finish
    /// still starts the title if it was the first (playback from where the
    /// player is rather than never).
    private func seekFinished(_ seeked: NativeTitle?, seekID: Int, finished: Bool) {
        guard let title = isCurrent(seeked), title.seeks == seekID else { return }
        title.seeking = false
        guard finished || !title.started else { return }
        restarted(title)
    }

    /// Playback (re)starts after the first seek or a seek: the position,
    /// `playbackRestart`, then play if the session wants it.
    private func restarted(_ title: NativeTitle) {
        title.positionMs = Self.ms(player.currentTime()) ?? title.positionMs
        title.capturedAt = DispatchTime.now().uptimeNanoseconds
        // A seek lets the next position through at once (mpv's `playback-restart`).
        emitPosition(title, title.positionMs, at: nil)
        emit(.playbackRestart)
        title.started = true
        if title.wantsPlay { player.play() }
    }

    private func select(_ kind: TrackType, engineID: Int?) {
        guard let title, let group = title.groups[kind] else { return }
        guard let engineID else {
            if group.allowsEmptySelection { title.item.select(nil, in: group) }
            return
        }
        guard group.options.indices.contains(engineID) else { return }
        title.item.select(group.options[engineID], in: group)
    }

    // MARK: - Observation

    private func observePlayer() {
        playerObservations = [
            player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in Self.onMain { self?.timeControlChanged() } },
            player.observe(\.volume, options: [.initial]) { @Sendable [weak self] _, _ in Self.onMain { self?.volumeChanged() } },
            player.observe(\.isMuted, options: [.initial]) { @Sendable [weak self] _, _ in Self.onMain { self?.volumeChanged() } },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: Self.positionInterval, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func observe(_ title: NativeTitle) {
        let item = title.item
        title.observations = [
            item.observe(\.status) { @Sendable [weak self, weak title] _, _ in Self.onMain { self?.statusChanged(title) } },
            item.observe(\.duration) { @Sendable [weak self, weak title] _, _ in Self.onMain { self?.durationChanged(title) } },
            item.observe(\.loadedTimeRanges) { @Sendable [weak self, weak title] _, _ in Self.onMain { self?.bufferedChanged(title) } },
            // HLS: the video track (and its format) shows up after `readyToPlay`.
            item.observe(\.tracks) { @Sendable [weak self, weak title] _, _ in Self.onMain { self?.videoMayHaveAppeared(title) } },
            item.observe(\.presentationSize) { @Sendable [weak self, weak title] _, _ in Self.onMain { self?.videoMayHaveAppeared(title) } },
        ]
        let center = NotificationCenter.default
        // `queue: .main`: delivered on the main thread. The notification
        // stays here; only the error's text (`describe`) crosses over.
        func on(_ name: Notification.Name, _ body: @escaping @MainActor @Sendable (AVPlayerEngine, NativeTitle, String?) -> Void) -> NSObjectProtocol {
            center.addObserver(forName: name, object: item, queue: .main) { [weak self, weak title] note in
                let error = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error).map(Self.describe)
                MainActor.assumeIsolated {
                    guard let self, let title, self.running, self.title === title else { return }
                    body(self, title, error)
                }
            }
        }
        title.notifications = [
            on(AVPlayerItem.didPlayToEndTimeNotification) { engine, title, _ in engine.ended(title) },
            on(AVPlayerItem.failedToPlayToEndTimeNotification) { engine, title, error in engine.failed(title, error) },
            on(AVPlayerItem.mediaSelectionDidChangeNotification) { engine, title, _ in engine.selectionChanged(title) },
        ]
    }

    private func isCurrent(_ observed: NativeTitle?) -> NativeTitle? {
        guard running, let title, title === observed else { return nil }
        return title
    }

    private func statusChanged(_ observed: NativeTitle?) {
        guard let title = isCurrent(observed) else { return }
        switch title.item.status {
        case .readyToPlay:
            guard !title.ready else { return }
            title.ready = true
            emit(.fileLoaded)
            durationChanged(title)
            title.loading = Task { [weak self, weak title] in
                guard let title else { return }
                guard let probe = self?.videoProbe else { return }
                let media = await NativeMedia.load(title.asset, item: title.item, video: probe)
                self?.mediaLoaded(media, for: title)
            }
            // Server streams list the whole title from 0: the seek is ours,
            // before playing. From 0 there is nothing to seek (a live stream
            // may not be seekable at all).
            if title.load.startMs > 0 {
                seek(to: title.load.startMs, exact: true)
            } else {
                restarted(title)
            }
        case .failed:
            failed(title, title.item.error.map(Self.describe))
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func mediaLoaded(_ media: NativeMedia, for loaded: NativeTitle) {
        guard let title = isCurrent(loaded) else { return }
        title.mediaLoaded = true
        title.video = media.video
        title.groups = media.groups
        title.audioOptions = media.audioTracks
        title.audioIn = media.audioIn
        selectPlanned(title)
        emitTracks(title)
        if !media.chapters.isEmpty { emit(.chapters(media.chapters)) }
        if let video = media.video {
            emit(.videoReconfig(gamma: video.gamma))
        } else {
            // The item may already list the video track the asset did not.
            videoMayHaveAppeared(title)
        }
    }

    /// The item's tracks or picture size changed. While no video format is
    /// known (HLS), reads it again once the item has a video track or a
    /// picture; when it is found: `videoReconfig`, then the tracks again. One
    /// read at a time; a change during a read asks for another.
    private func videoMayHaveAppeared(_ observed: NativeTitle?) {
        guard let title = isCurrent(observed), title.mediaLoaded, title.video == nil else { return }
        let item = title.item
        guard item.tracks.contains(where: { $0.assetTrack?.mediaType == .video }) || item.presentationSize.width > 0 else { return }
        guard title.videoRead == nil else {
            title.readVideoAgain = true
            return
        }
        title.readVideoAgain = false
        let probe = videoProbe
        title.videoRead = Task { [weak self, weak title] in
            guard let title else { return }
            let video = await probe(title.asset, title.item)
            self?.videoRead(video, for: title)
        }
    }

    private func videoRead(_ video: NativeMedia.Video?, for read: NativeTitle) {
        guard let title = isCurrent(read) else { return }
        title.videoRead = nil
        guard let video else {
            if title.readVideoAgain { videoMayHaveAppeared(title) }
            return
        }
        title.video = video
        emit(.videoReconfig(gamma: video.gamma))
        emitTracks(title)
    }

    /// The decision's audio and subtitle streams, matched to the options.
    private func selectPlanned(_ title: NativeTitle) {
        let source = title.load.source ?? MediaSource(id: title.load.decision.sourceID)
        if let audio = title.load.decision.audioStream, let group = title.groups[.audio] {
            let tracks = NativeTracks.match(streams: source, options: group.options, kind: .audio)
            if let id = tracks.first(where: { $0.streamIndex == audio })?.engineID {
                title.item.select(group.options[id], in: group)
            }
        }
        if let group = title.groups[.sub] {
            var option: AVMediaSelectionOption?
            if case let .local(index, external: false) = title.load.decision.subtitles {
                let tracks = NativeTracks.match(streams: source, options: group.options, kind: .sub)
                option = tracks.first { $0.streamIndex == index }.map { group.options[$0.engineID] }
            }
            if option != nil || group.allowsEmptySelection { title.item.select(option, in: group) }
        }
    }

    /// Another audio or subtitle option plays: new tracks, new audio format.
    private func selectionChanged(_ title: NativeTitle) {
        emitTracks(title)
        title.audioRefresh?.cancel()
        title.audioRefresh = Task { [weak self, weak title] in
            guard let title else { return }
            let params = await NativeMedia.playingAudio(title.item)
            guard !Task.isCancelled, self?.isCurrent(title) != nil, let params else { return }
            title.audioIn = params
        }
    }

    private func emitTracks(_ title: NativeTitle) {
        guard title.mediaLoaded else { return }
        let source = title.load.source ?? MediaSource(id: title.load.decision.sourceID)
        let selection = title.item.currentMediaSelection
        var tracks: [Track] = []
        let size = title.item.presentationSize
        if title.video != nil || size.width > 0 {
            let video = NativeTracks.match(streams: source, options: [NativeTracks.Option(language: nil, selected: true)], kind: .video)
            tracks += video.map { t in
                var t = t
                if size.width > 0 { (t.width, t.height) = (Int(size.width), Int(size.height)) }
                return t
            }
        }
        if let group = title.groups[.audio] {
            tracks += NativeTracks.match(streams: source, options: group.options, kind: .audio, selected: selection.selectedMediaOption(in: group))
        } else {
            tracks += NativeTracks.match(streams: source, options: title.audioOptions, kind: .audio)
        }
        if let group = title.groups[.sub] {
            tracks += NativeTracks.match(streams: source, options: group.options, kind: .sub, selected: selection.selectedMediaOption(in: group))
        }
        guard tracks != title.lastTracks else { return }
        title.lastTracks = tracks
        emit(.tracks(tracks))
    }

    private func durationChanged(_ observed: NativeTitle?) {
        guard let title = isCurrent(observed), title.ready, let ms = Self.ms(title.item.duration), ms != title.durationMs else { return }
        title.durationMs = ms
        emit(.duration(ms: ms))
    }

    private func bufferedChanged(_ observed: NativeTitle?) {
        guard let title = isCurrent(observed) else { return }
        let now = ContinuousClock.now
        guard title.lastBufferedAt.map({ now - $0 >= Self.throttle }) ?? true else { return }
        emitBuffered(title, at: now)
    }

    /// The end of the loaded range around the playhead (mpv's `demuxer-cache-time`).
    private func emitBuffered(_ title: NativeTitle, at now: ContinuousClock.Instant) {
        let current = player.currentTime()
        let ranges = title.item.loadedTimeRanges.map(\.timeRangeValue)
        // A playhead outside every loaded range (just after a seek) says nothing.
        guard let range = ranges.first(where: { $0.containsTime(current) }),
              let end = Self.ms(range.end), end != title.bufferedMs else { return }
        title.bufferedMs = end
        title.lastBufferedAt = now
        emit(.buffered(ms: end))
    }

    /// The periodic observer fires every 250 ms of *media* time; the
    /// session gets at most one position per 250 ms of wall time (faster
    /// than 1×), never past the duration. The live timing keeps every value.
    private func tick() {
        guard running, let title, title.started, !title.ended, !title.failed else { return }
        guard var ms = Self.ms(player.currentTime()) else { return }
        if let duration = title.durationMs { ms = min(ms, duration) }
        let now = ContinuousClock.now
        title.positionMs = ms
        title.capturedAt = DispatchTime.now().uptimeNanoseconds
        guard ms != title.emittedPositionMs, title.lastPositionAt.map({ now - $0 >= Self.minimumGap }) ?? true else { return }
        emitPosition(title, ms, at: now)
        if title.lastBufferedAt.map({ now - $0 >= Self.throttle }) ?? true { emitBuffered(title, at: now) }
    }

    private func emitPosition(_ title: NativeTitle, _ ms: Int, at now: ContinuousClock.Instant?) {
        title.emittedPositionMs = ms
        title.lastPositionAt = now
        emit(.position(ms: ms))
    }

    private func timeControlChanged() {
        guard running, let title, title.started, !title.ended, !title.failed else { return }
        switch player.timeControlStatus {
        case .paused:
            // At a natural end AVPlayer pauses, and this hop can run before
            // `didPlayToEndTime`: that is the end, not a pause.
            if let duration = title.durationMs, let now = Self.ms(player.currentTime()), now >= duration {
                ended(title)
                return
            }
            // Paused from outside (Control Center, a headset, an interruption).
            setBuffering(title, false)
            if title.wantsPlay {
                title.wantsPlay = false
                emit(.paused(true))
            }
        case .playing:
            setBuffering(title, false)
            if !title.wantsPlay {
                title.wantsPlay = true
                emit(.paused(false))
            }
        case .waitingToPlayAtSpecifiedRate:
            let reason = player.reasonForWaitingToPlay
            // Only a wait for data is buffering: `evaluatingBufferingRate`
            // happens at almost every start and would flicker.
            setBuffering(title, reason == .toMinimizeStalls || reason == .noItemToPlay)
        @unknown default:
            break
        }
    }

    private func setBuffering(_ title: NativeTitle, _ buffering: Bool) {
        guard title.buffering != buffering else { return }
        title.buffering = buffering
        emit(.buffering(buffering))
    }

    private func volumeChanged() {
        guard running else { return }
        let volume = (Double(player.volume) * 100).rounded()
        if volume != lastVolume {
            lastVolume = volume
            emit(.volume(volume))
        }
        if player.isMuted != lastMuted {
            lastMuted = player.isMuted
            emit(.muted(player.isMuted))
        }
    }

    private func ended(_ title: NativeTitle) {
        guard !title.ended else { return }
        title.ended = true
        setBuffering(title, false)
        if let duration = title.durationMs {
            title.positionMs = duration
            if duration != title.emittedPositionMs { emitPosition(title, duration, at: ContinuousClock.now) }
        }
        emit(.endReached)
    }

    /// `message`: the error as `describe` gives it, already redacted.
    private func failed(_ title: NativeTitle, _ message: String?) {
        guard !title.failed else { return }
        title.failed = true
        log.error("the system player failed: \(message ?? "no reason given", privacy: .public)")
        emit(.endFileError(message))
    }

    // MARK: - Lifetime

    /// Drops the current title: no callback of it reaches the session any more.
    private func closeTitle() {
        guard let title else { return }
        self.title = nil
        title.close()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func teardown() {
        guard running else { return }
        closeTitle()
        running = false
        for observation in playerObservations { observation.invalidate() }
        playerObservations = []
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        continuation.yield(.shutdown)
        continuation.finish()
    }

    private func emit(_ event: EngineEvent) {
        guard running else { return }
        continuation.yield(event)
    }

    // MARK: - Helpers

    private func ensureRunning() throws(FlickError) {
        guard running else { throw .playback(FlickCode.plrNotRunning.tag("The video engine is not running. Restart Flick.")) }
    }

    private static func finite(_ value: Double, _ what: String) throws(FlickError) -> Double {
        guard value.isFinite else { throw .invalid(FlickCode.plrCommand.tag("The \(what) must be a number.")) }
        return value
    }

    /// 0…100 (the session's scale, mpv's 100 = unity) to AVPlayer's 0…1.
    nonisolated static func playerVolume(_ volume: Double) -> Float {
        Float(min(max(volume, 0), 100) / 100)
    }

    nonisolated static func ms(_ time: CMTime) -> Int? {
        guard time.isNumeric, time.seconds.isFinite else { return nil }
        return Int((time.seconds * 1000).rounded())
    }

    /// The error's text and its chain of codes, tokens masked (an
    /// AVFoundation error can quote the URL it failed on).
    nonisolated static func describe(_ error: any Error) -> String {
        let ns = error as NSError
        var codes = ["\(ns.domain) \(ns.code)"]
        var underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        while let u = underlying, codes.count < 4 {
            codes.append("\(u.domain) \(u.code)")
            underlying = u.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return Redact.tokens("\(ns.localizedDescription) (\(codes.joined(separator: "; ")))")
    }

    /// Runs `body` on the main actor, after the current turn: KVO and seek
    /// callbacks come on any thread, sometimes while AVPlayer is mid-call.
    nonisolated static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
    }
}

/// One loaded title: its item and what was learnt about it.
@MainActor
final class NativeTitle {
    let asset: AVURLAsset
    let item: AVPlayerItem
    let load: EngineLoad
    var observations: [NSKeyValueObservation] = []
    var notifications: [NSObjectProtocol] = []
    var loading: Task<Void, Never>?
    var audioRefresh: Task<Void, Never>?
    /// The asset's resource loader delegate (held here: the loader keeps it weakly).
    var trust: SelfSignedLoader?

    var ready = false
    /// `NativeMedia.load` has answered (groups, formats, chapters).
    var mediaLoaded = false
    var video: NativeMedia.Video?
    /// A read of the video format in flight (HLS, after `readyToPlay`).
    var videoRead: Task<Void, Never>?
    var readVideoAgain = false
    var seeking = false
    /// The first seek (to `startMs`) is done: playback may run.
    var started = false
    var wantsPlay = true
    var ended = false
    var failed = false
    var buffering = false
    var seeks = 0
    var positionMs = 0
    var capturedAt: UInt64?
    var durationMs: Int?
    var bufferedMs: Int?
    var lastBufferedAt: ContinuousClock.Instant?
    var lastPositionAt: ContinuousClock.Instant?
    var emittedPositionMs: Int?
    var lastTracks: [Track]?

    var groups: [TrackType: AVMediaSelectionGroup] = [:]
    /// The asset's audio tracks when it has no audible group.
    var audioOptions: [NativeTracks.Option] = []
    var audioIn: AudioParams?

    init(asset: AVURLAsset, item: AVPlayerItem, load: EngineLoad) {
        self.asset = asset
        self.item = item
        self.load = load
    }

    func close() {
        for observation in observations { observation.invalidate() }
        observations = []
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications = []
        loading?.cancel()
        audioRefresh?.cancel()
        videoRead?.cancel()
    }
}

/// Answers the server certificate challenges of an AVPlayer asset when the
/// person accepts self-signed certificates; anything else is AVFoundation's.
/// An AirPlay receiver fetches the stream itself and checks it on its own.
final class SelfSignedLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    static let queue = DispatchQueue(label: "com.seoloon.flick.avplayer.trust")
    let trust: TrustPolicy

    init(trust: TrustPolicy) {
        self.trust = trust
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForResponseTo authenticationChallenge: URLAuthenticationChallenge) -> Bool {
        guard let (disposition, credential) = trust.answer(authenticationChallenge),
              disposition == .useCredential, let credential else { return false }
        authenticationChallenge.sender?.use(credential, for: authenticationChallenge)
        return true
    }
}
