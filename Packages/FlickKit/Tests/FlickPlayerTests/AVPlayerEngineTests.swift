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
    /// (D14: no boost with the system player); a shut-down engine refuses work.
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

extension AVPlayerEngineTests {
    /// Review focus 1: the server said SDR, the stream is PQ. The engine reads
    /// the transfer function of the video track and `Reconcile.video`
    /// corrects the SDR plan.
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
