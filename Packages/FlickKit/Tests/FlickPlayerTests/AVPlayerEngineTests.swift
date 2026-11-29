import AVFoundation
import Foundation
import Synchronization
import Testing
import FlickCore
@testable import FlickPlayer

// `AVPlayerEngine`, the system player behind the engine contract. The two
// playback tests run on the macOS host (no network, no window): they generate
// Task 1's sample media into their own temporary folder.

/// Collects what an engine emits.
private final class Collected: Sendable {
    private let events = Mutex<[EngineEvent]>([])
    func append(_ e: EngineEvent) { events.withLock { $0.append(e) } }
    var all: [EngineEvent] { events.withLock { $0 } }
}

private func decision(_ video: VideoOutputPlan = .sdr) -> PlaybackDecision {
    PlaybackDecision(
        label: .directPlay,
        sourceID: "s",
        delivery: .direct,
        videoStream: 0,
        video: video,
        audio: .none,
        subtitles: .none,
        hardwareDecode: true,
        engine: .native
    )
}

@Suite struct AVPlayerEngineTests {
    /// Delays have no AVPlayer equivalent; the volume never goes past 1.0
    /// (D14: no boost with the system player); fill is the layer's video
    /// gravity; a shut-down engine refuses work.
    @Test @MainActor func delaysAreUnsupportedAndTheVolumeStopsAtOne() async throws {
        let engine = AVPlayerEngine(settings: Settings())
        let out = Collected()
        let consumer = Task { for await event in engine.events { out.append(event) } }
        #expect(engine.kind == .native)
        #expect(engine.videoLayer === engine.playerLayer)
        #expect(engine.pictureInPicture != nil)
        #expect(engine.player.allowsExternalPlayback)
        #expect(engine.liveTiming() == nil)
        for command in [PlayerCommand.setSubtitleDelay(ms: 100), .setAudioDelay(ms: -50)] {
            let error = #expect(throws: FlickError.self) { try engine.send(command) }
            guard case .unsupported? = error else { Issue.record("\(String(describing: error))"); continue }
            #expect(error?.code == FlickCode.plrCommand.id)
        }
        try engine.send(.setVolume(150))
        #expect(engine.player.volume == 1)
        try engine.send(.setVolume(40))
        #expect(abs(engine.player.volume - 0.4) < 0.0001)
        #expect(throws: FlickError.self) { try engine.send(.setVolume(.nan)) }
        try engine.send(.setSpeed(9))
        #expect(engine.player.defaultRate == 4)
        #expect(engine.playerLayer.videoGravity == .resizeAspect)
        try engine.send(.setFill(true))
        #expect(engine.playerLayer.videoGravity == .resizeAspectFill)
        try engine.send(.setFill(false))
        #expect(engine.playerLayer.videoGravity == .resizeAspect)
        engine.shutdown()
        await consumer.value
        #expect(throws: FlickError.self) { try engine.send(.setPause(true)) }
        let events = out.all
        #expect(events.contains { if case .volume(40) = $0 { true } else { false } })
        #expect(!events.contains { if case .volume(let v) = $0 { v > 100 } else { false } })
        if case .shutdown = events.last {} else { Issue.record("last event \(String(describing: events.last))") }
    }
}

// MARK: - Playback (macOS host)

#if os(macOS)
/// Task 1's sample media, written by `scripts/make-sample-media.swift` into a
/// fresh temporary folder (one source of truth for the media: the script).
private func makeSampleMedia() async throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "flick-avplayer-\(UUID().uuidString)", directoryHint: .isDirectory)
    let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "scripts/make-sample-media.swift")
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/swift")
    process.arguments = [script.path(percentEncoded: false), dir.path(percentEncoded: false)]
    process.standardOutput = FileHandle.nullDevice
    let status: Int32 = try await withCheckedThrowingContinuation { c in
        process.terminationHandler = { c.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch { c.resume(throwing: error) }
    }
    try #require(status == 0, "make-sample-media.swift failed")
    return dir
}

/// Plays `file` on a real AVPlayer (no layer on screen) at `rate` and
/// collects its events until `done` or 30 s.
@MainActor private func play(_ file: URL, rate: Float = 1, startMs: Int = 0, source: MediaSource? = nil, until done: @escaping @Sendable ([EngineEvent]) -> Bool) async throws -> [EngineEvent] {
    let engine = AVPlayerEngine(settings: Settings())
    engine.player.defaultRate = rate
    let out = Collected()
    let consumer = Task { for await event in engine.events { out.append(event) } }
    try engine.load(EngineLoad(target: StreamTarget(url: URL(filePath: "/unused"), tokenizedURL: file), startMs: startMs, decision: decision(), settings: Settings(), source: source))
    let deadline = ContinuousClock.now + .seconds(30)
    while !done(out.all), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    engine.shutdown()
    await consumer.value
    return out.all
}

/// Opens `file` on `engine` (the tokenized URL is the one AVPlayer opens).
@MainActor private func open(_ engine: AVPlayerEngine, _ file: URL, startMs: Int = 0) throws {
    try engine.load(EngineLoad(target: StreamTarget(url: URL(filePath: "/unused"), tokenizedURL: file), startMs: startMs, decision: decision(), settings: Settings()))
}

/// Waits until `done` holds for what `out` collected, or 30 s.
@MainActor private func wait(_ out: Collected, until done: ([EngineEvent]) -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while !done(out.all), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
}

/// Counts calls to the video probe (main actor only).
@MainActor private final class Calls {
    var count = 0
}

extension AVPlayerEngineTests {
    /// Review focus 1: the server said SDR, the stream is PQ. The engine reads
    /// the transfer function of the video track and `Reconcile.video`
    /// corrects the SDR plan.
    /// macOS shares one AVPlayer between engines (`AirPlayHost`, task 18):
    /// a new engine on it keeps nothing of the last one's mute or speed.
    @Test @MainActor func aSharedPlayerKeepsNothingOfTheLastEngine() throws {
        let player = AVPlayer()
        let first = AVPlayerEngine(settings: Settings(), player: player)
        try first.send(.setMute(true))
        try first.send(.setSpeed(2))
        #expect(player.isMuted)
        #expect(player.defaultRate == 2)
        first.shutdown()
        let second = AVPlayerEngine(settings: Settings(), player: player)
        #expect(second.player === player)
        #expect(!player.isMuted)
        #expect(player.defaultRate == 1)
        #expect(player.allowsExternalPlayback)
        second.shutdown()
    }

    @Test @MainActor func avPlayerObservedPQCorrectsAnSDRPlan() async throws {
        let dir = try await makeSampleMedia()
        defer { try? FileManager.default.removeItem(at: dir) }
        let events = try await play(dir.appending(path: "hdr10-hevc.mp4")) { events in
            events.contains { if case .videoReconfig = $0 { true } else { false } }
        }
        let gammas = events.compactMap { if case .videoReconfig(let g) = $0 { g } else { nil } }
        let gamma = try #require(gammas.first, "\(events)")
        #expect(gamma == "pq")
        #expect(!events.contains { if case .endFileError = $0 { true } else { false } })

        let toneMapped = try #require(Reconcile.video(decision: decision(.sdr), observedGamma: gamma, display: nil, settings: Settings()))
        #expect(toneMapped.1.code == "metadata-mismatch")
        guard case .toneMapToSDR = toneMapped.0 else { Issue.record("\(toneMapped.0)"); return }
        let hdr = DisplayCapabilities(id: "1", name: "HDR", isPrimary: true, width: 3840, height: 2160, hdr: .active(maxLuminance: 1000, minLuminance: nil, maxFullFrameLuminance: nil))
        let passthrough = try #require(Reconcile.video(decision: decision(.sdr), observedGamma: gamma, display: hdr, settings: Settings()))
        #expect(passthrough.0 == .hdrPassthrough(format: "HDR10"))
    }

    /// The same file at 8×: duration, positions, then a normal end.
    @Test @MainActor func avPlayerReportsDurationAndEnd() async throws {
        let dir = try await makeSampleMedia()
        defer { try? FileManager.default.removeItem(at: dir) }
        let events = try await play(dir.appending(path: "hdr10-hevc.mp4"), rate: 8) { events in
            events.contains { if case .endReached = $0 { true } else { false } }
        }
        let loaded = try #require(events.firstIndex { if case .fileLoaded = $0 { true } else { false } }, "\(events)")
        let durations = events.compactMap { if case .duration(let ms) = $0 { ms } else { nil } }
        let duration = try #require(durations.last)
        #expect(abs(duration - 10_000) <= 100, "\(duration) ms")
        let firstDuration = try #require(events.firstIndex { if case .duration = $0 { true } else { false } })
        #expect(loaded <= firstDuration)
        #expect(events.contains { if case .playbackRestart = $0 { true } else { false } })
        let positions = events.compactMap { if case .position(let ms) = $0 { ms } else { nil } }
        #expect(positions.count >= 2, "\(positions)")
        #expect(positions == positions.sorted(), "\(positions)")
        let end = try #require(events.firstIndex { if case .endReached = $0 { true } else { false } }, "\(events)")
        #expect(firstDuration < end)
        #expect(!events.contains { if case .endFileError = $0 { true } else { false } })
        // Once ended, the engine does not report a pause (the end is not a pause).
        #expect(!events[end...].contains { if case .paused(true) = $0 { true } else { false } })
        if case .shutdown = events.last {} else { Issue.record("last event \(String(describing: events.last))") }
    }

    /// The SDR sample, resumed at 3 s: its video and audio tracks matched to
    /// the server's streams (D22), its chapter, an SDR transfer function, and
    /// the seek to the start position before playing.
    @Test @MainActor func avPlayerListsTracksAndChaptersOfTheSDRSample() async throws {
        let dir = try await makeSampleMedia()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = MediaSource(
            id: "s",
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, range: .sdr)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, language: "eng", title: "Stereo")]
        )
        let events = try await play(dir.appending(path: "sdr-h264.mp4"), startMs: 3_000, source: source) { events in
            events.contains { if case .videoReconfig = $0 { true } else { false } }
                && events.contains { if case .playbackRestart = $0 { true } else { false } }
        }
        let positions = events.compactMap { if case .position(let ms) = $0 { ms } else { nil } }
        #expect(positions.first.map { abs($0 - 3_000) <= 50 } == true, "\(positions)")
        let tracks = try #require(events.compactMap { if case .tracks(let t) = $0 { t } else { nil } }.last, "\(events)")
        #expect(tracks.first { $0.kind == .video }?.streamIndex == 0, "\(tracks)")
        #expect(tracks.first { $0.kind == .audio }?.streamIndex == 1, "\(tracks)")
        #expect(tracks.first { $0.kind == .audio }?.title == "Stereo")
        let chapters = events.compactMap { if case .chapters(let c) = $0 { c } else { nil } }.last
        #expect(chapters?.map(\.title) == ["Chapter 1"], "\(String(describing: chapters))")
        #expect(events.contains { if case .videoReconfig(gamma: "bt.1886") = $0 { true } else { false } })
    }

    /// HLS (Task 11 review, Important 1): at `readyToPlay` the item has no
    /// readable video format yet. The probe is injected to answer nothing the
    /// first time, as an HLS item does; the engine reads it again once the
    /// item lists a video track, then emits `videoReconfig` (so the
    /// reconciliation runs), the tracks with the video, and the frame rate.
    @Test @MainActor func aVideoFormatThatAppearsLateStillReachesReconciliation() async throws {
        let dir = try await makeSampleMedia()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = AVPlayerEngine(settings: Settings())
        let calls = Calls()
        engine.videoProbe = { asset, item in
            calls.count += 1
            return calls.count == 1 ? nil : await NativeMedia.video(asset, item: item)
        }
        let out = Collected()
        let consumer = Task { for await event in engine.events { out.append(event) } }
        try open(engine, dir.appending(path: "hdr10-hevc.mp4"))
        try await wait(out) { events in events.contains { if case .videoReconfig = $0 { true } else { false } } }
        let fps = engine.stats().containerFPS
        engine.shutdown()
        await consumer.value
        let events = out.all
        #expect(calls.count >= 2)
        #expect(events.compactMap { if case .videoReconfig(let g) = $0 { g } else { nil } } == ["pq"], "\(events)")
        let tracks = try #require(events.compactMap { if case .tracks(let t) = $0 { t } else { nil } }.last)
        #expect(tracks.contains { $0.kind == .video }, "\(tracks)")
        #expect(fps == 30)
    }

    /// Nothing arrives after `stop()`; after loading A then B, none of A's
    /// events arrive (A is the PQ file: B's only `videoReconfig` is SDR).
    /// After the end, unpausing does nothing (mpv's `keep-open` stays paused).
    @Test @MainActor func noEventsAfterStopOrFromAReplacedTitle() async throws {
        let dir = try await makeSampleMedia()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = AVPlayerEngine(settings: Settings())
        let out = Collected()
        let consumer = Task { for await event in engine.events { out.append(event) } }
        func count(_ events: ArraySlice<EngineEvent>, _ match: (EngineEvent) -> Bool) -> Int { events.filter(match).count }

        // A, replaced by B as soon as A is open (A's media inspection still running).
        try open(engine, dir.appending(path: "hdr10-hevc.mp4"))
        try await wait(out) { events in events.contains { if case .fileLoaded = $0 { true } else { false } } }
        let atB = out.all.count
        try open(engine, dir.appending(path: "sdr-h264.mp4"), startMs: 9_500)
        try await wait(out) { events in events.contains { if case .endReached = $0 { true } else { false } } }
        let afterB = out.all[atB...]
        #expect(count(afterB) { if case .fileLoaded = $0 { true } else { false } } == 1, "\(afterB)")
        #expect(!afterB.contains { if case .videoReconfig(gamma: "pq") = $0 { true } else { false } }, "\(afterB)")
        #expect(afterB.contains { if case .videoReconfig(gamma: "bt.1886") = $0 { true } else { false } })

        // After the end: unpausing emits nothing and does not restart.
        let atEnd = out.all.count
        try engine.send(.setPause(false))
        try await Task.sleep(for: .milliseconds(300))
        #expect(out.all.count == atEnd, "\(out.all[atEnd...])")

        // Stopped while playing: nothing more until shutdown.
        try open(engine, dir.appending(path: "sdr-h264.mp4"))
        try await wait(out) { events in events.count > atEnd && events[atEnd...].contains { if case .position(let ms) = $0 { ms > 0 } else { false } } }
        engine.stop()
        #expect(engine.liveTiming() == nil)
        let atStop = out.all.count
        try await Task.sleep(for: .seconds(1))
        #expect(out.all.count == atStop, "\(out.all[atStop...])")
        engine.shutdown()
        await consumer.value
        #expect(out.all.count == atStop + 1)
        if case .shutdown = out.all.last {} else { Issue.record("last event \(String(describing: out.all.last))") }
    }

    /// A file AVPlayer cannot open ends on an error, never on `endReached`.
    @Test @MainActor func aMissingFileEndsOnAnError() async throws {
        let events = try await play(URL(filePath: "/nonexistent/flick.mp4")) { events in
            events.contains { if case .endFileError = $0 { true } else { false } }
        }
        #expect(events.contains { if case .endFileError(let m) = $0 { m != nil } else { false } }, "\(events)")
        #expect(!events.contains { if case .endReached = $0 { true } else { false } })
    }
}
#endif
