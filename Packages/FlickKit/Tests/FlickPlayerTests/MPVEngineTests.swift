import Foundation
import Synchronization
import QuartzCore
import Testing
import FlickCore
import FlickCapabilities
@testable import FlickPlayer

// `MPVEngine`, `MPVEventLoop` and `MPVHandle`. Port of `DESK/crates/player/src/engine.rs`
// (event thread, 250 ms throttle) and of `command` / `stats` / `live_timing`
// in `DESK/crates/player/src/lib.rs`, plus the threading rule R-T10-1: no
// libmpv call on the main thread.
//
// The two libmpv tests need `FLICK_MPV_TESTS=1` (macOS host, `vo=null`); they
// generate Task 1's sample media into their own temporary folder.

// MARK: - Fakes

/// A clock the scripted source moves forward event by event.
private final class FakeClock: Sendable {
    private let start = ContinuousClock.now
    private let offset = Mutex(Duration.zero)
    var now: ContinuousClock.Instant { start + offset.withLock { $0 } }
    func set(_ d: Duration) { offset.withLock { $0 = d } }
}

/// Hands out events at given times.
private final class ScriptedSource: MPVEventSource, @unchecked Sendable {
    private var script: [(Duration, MPVRawEvent)]
    private let clock: FakeClock

    init(_ clock: FakeClock, _ script: [(Duration, MPVRawEvent)]) {
        self.clock = clock
        self.script = script
    }

    func nextEvent() -> MPVRawEvent? {
        guard !script.isEmpty else { return nil }
        let (at, event) = script.removeFirst()
        clock.set(at)
        return event
    }
}

/// Records every libmpv call the engine makes, with the thread it was made on.
private final class FakeClient: MPVClient, @unchecked Sendable {
    struct Call: Equatable {
        var op: String
        var name: String
        var value: MPVNode?
        var onMain: Bool
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _replyIDs: [String: UInt64] = [:]
    private var queued: [MPVRawEvent] = []
    private var wake: (@Sendable () -> Void)?
    /// When set, every call waits on it first: a core that does not answer.
    let gate: DispatchSemaphore?

    init(gate: DispatchSemaphore? = nil) {
        self.gate = gate
    }

    var calls: [Call] { lock.withLock { _calls } }

    /// The reply id of the last command starting with `prefix`.
    func replyID(of prefix: String) -> UInt64? {
        lock.withLock { _replyIDs.first { $0.key.hasPrefix(prefix) }?.value }
    }

    var subtitleAdds: [String] { calls.filter { $0.name.hasPrefix("sub-add") }.map(\.name) }

    private func record(_ op: String, _ name: String, _ value: MPVNode?) {
        _ = gate?.wait(timeout: .now() + 5)
        let call = Call(op: op, name: name, value: value, onMain: Thread.isMainThread)
        lock.withLock { _calls.append(call) }
    }

    func setPropertyAsync(_ name: String, _ value: MPVNode, replyID: UInt64) throws(FlickError) {
        record("set", name, value)
    }

    func commandAsync(_ args: [String], replyID: UInt64) throws(FlickError) {
        let text = args.joined(separator: " ")
        lock.withLock { _replyIDs[text] = replyID }
        record("command", text, nil)
    }

    func propertyAsync(_ name: String, replyID: UInt64) throws(FlickError) {
        record("get", name, nil)
    }

    func setWakeup(_ body: @escaping @Sendable () -> Void) {
        lock.withLock { wake = body }
    }

    func nextEvent() -> MPVRawEvent? {
        lock.withLock { queued.isEmpty ? nil : queued.removeFirst() }
    }

    func push(_ events: [MPVRawEvent]) {
        let wake = lock.withLock {
            queued += events
            return self.wake
        }
        wake?()
    }
}

/// Collects what an engine emits.
private final class Collected: Sendable {
    private let events = Mutex<[EngineEvent]>([])
    func append(_ e: EngineEvent) { events.withLock { $0.append(e) } }
    var all: [EngineEvent] { events.withLock { $0 } }
}

private func positions(_ events: [EngineEvent]) -> [Int] {
    events.compactMap { if case .position(let ms) = $0 { ms } else { nil } }
}

private func buffered(_ events: [EngineEvent]) -> [Int] {
    events.compactMap { if case .buffered(let ms) = $0 { ms } else { nil } }
}

private func decision(_ video: VideoOutputPlan = .sdr) -> PlaybackDecision {
    PlaybackDecision(
        label: .directPlay,
        sourceID: "s",
        delivery: .direct,
        videoStream: 0,
        audioStream: 1,
        video: video,
        audio: .pcm(sourceChannels: 2, outputChannels: 2, downmix: false, spatialLost: false),
        subtitles: .none,
        hardwareDecode: true,
        reasons: []
    )
}

// MARK: - Event loop

/// Every engine test, so `--filter MPVEngineTests` runs them all.
@Suite struct MPVEngineTests {}

extension MPVEngineTests {
    @Suite struct EventLoop {
        /// `time-pos` and `demuxer-cache-time` reach the session at most every
        /// 250 ms (`POSITION_INTERVAL`); a `playback-restart` (after a seek) lets
        /// the next position through at once. The live timing keeps every value.
        @Test func eventLoopThrottlesPositionTo250ms() {
            let clock = FakeClock()
            let live = MPVLiveState()
            let loop = MPVEventLoop(live: live, now: { clock.now })
            let pos = { (s: Double) in MPVRawEvent.propertyChange(name: "time-pos", value: .double(s)) }
            let cache = { (s: Double) in MPVRawEvent.propertyChange(name: "demuxer-cache-time", value: .double(s)) }
            let source = ScriptedSource(clock, [
                (.zero, .fileLoaded),
                (.milliseconds(0), pos(1.0)),
                (.milliseconds(100), pos(1.1)),
                (.milliseconds(240), pos(1.24)),
                (.milliseconds(260), pos(1.26)),
                (.milliseconds(270), cache(5.0)),
                (.milliseconds(400), cache(5.1)),
                (.milliseconds(530), cache(5.3)),
                (.milliseconds(400), .playbackRestart),
                (.milliseconds(410), pos(30.0)),
                (.milliseconds(420), pos(30.01)),
                (.milliseconds(600), pos(30.2)),
                (.milliseconds(700), pos(30.3)),
            ])
            let out = Collected()
            loop.drain(source) { out.append($0) }
            #expect(positions(out.all) == [1000, 1260, 30000, 30300])
            #expect(buffered(out.all) == [5000, 5300])
            #expect(live.timing()?.positionSecs == 30.3)
        }

        /// Unthrottled live timing, from the observed values; `nil` until a file
        /// is loaded and again once it ends.
        @Test func liveTimingFollowsEveryObservedValue() {
            let clock = FakeClock()
            let live = MPVLiveState()
            let loop = MPVEventLoop(live: live, now: { clock.now })
            let out = Collected()
            loop.drain(ScriptedSource(clock, [(.zero, .propertyChange(name: "time-pos", value: .double(3)))])) { out.append($0) }
            #expect(live.timing() == nil, "nothing loaded yet")
            loop.drain(ScriptedSource(clock, [
                (.zero, .fileLoaded),
                (.milliseconds(10), .propertyChange(name: "time-pos", value: .double(4))),
                (.milliseconds(20), .propertyChange(name: "time-pos", value: .double(4.02))),
                (.milliseconds(30), .propertyChange(name: "speed", value: .double(1.5))),
                (.milliseconds(40), .propertyChange(name: "pause", value: .flag(true))),
                (.milliseconds(50), .propertyChange(name: "paused-for-cache", value: .flag(true))),
            ])) { out.append($0) }
            let timing = live.timing()
            #expect(timing?.positionSecs == 4.02)
            #expect(timing?.speed == 1.5)
            #expect(timing?.paused == true)
            #expect(timing?.buffering == true)
            #expect(timing?.capturedAt != nil)
            loop.drain(ScriptedSource(clock, [(.milliseconds(60), .endFile(reason: .stop, error: nil))])) { out.append($0) }
            #expect(live.timing() == nil, "stopped")
        }

        /// Ends and failures, as the contract says: `endFileError` only on an
        /// error; `endReached` once per file; the `ao` log line becomes
        /// `.audioOutputFailed`; a failed `loadfile` reply ends the file too.
        @Test func eventLoopMapsEndsAndAudioFailures() {
            let clock = FakeClock()
            let loop = MPVEventLoop(live: MPVLiveState(), now: { clock.now })
            let load = loop.register("loadfile https://srv/v?api_key=secret", isLoad: true)
            let out = Collected()
            loop.drain(ScriptedSource(clock, [
                (.zero, .log(prefix: "ao", level: "error", text: "Failed to initialize audio driver 'coreaudio'\n")),
                (.zero, .log(prefix: "ao/coreaudio", level: "error", text: "something else\n")),
                (.zero, .fileLoaded),
                (.zero, .propertyChange(name: "eof-reached", value: .flag(true))),
                (.zero, .endFile(reason: .eof, error: nil)),
                (.zero, .endFile(reason: .stop, error: nil)),
                (.zero, .endFile(reason: .error, error: "loading failed")),
                (.zero, .endFile(reason: .error, error: nil)),
                (.zero, .commandReply(id: load, error: "invalid parameter")),
                (.zero, .shutdown),
            ])) { out.append($0) }
            var summary: [String] = []
            for event in out.all {
                switch event {
                case .audioOutputFailed(let text): summary.append("ao:\(text)")
                case .fileLoaded: summary.append("loaded")
                case .endReached: summary.append("end")
                case .endFileError(let why): summary.append("error:\(why ?? "nil")")
                case .shutdown: summary.append("shutdown")
                default: summary.append("other")
                }
            }
            #expect(summary == [
                "ao:Failed to initialize audio driver 'coreaudio'", "loaded", "end",
                "error:loading failed", "error:nil", "error:invalid parameter", "shutdown",
            ])
        }

        /// Typed events; the file's own properties (duration, tracks, chapters)
        /// only once it is loaded, as the session expects them.
        @Test func propertiesBecomeTypedEvents() {
            let clock = FakeClock()
            let loop = MPVEventLoop(live: MPVLiveState(), now: { clock.now })
            let out = Collected()
            loop.drain(ScriptedSource(clock, [
                // mpv reports these before `file-loaded`: held, then sent right after it.
                (.zero, .propertyChange(name: "track-list", value: .array([]))),
                (.zero, .propertyChange(name: "duration", value: .double(9.5))),
                (.zero, .propertyChange(name: "track-list", value: .array([.map(["type": .string("video"), "id": .int64(1), "ff-index": .int64(0)])]))),
                (.zero, .fileLoaded),
                (.zero, .propertyChange(name: "duration", value: .double(10.0))),
                (.zero, .propertyChange(name: "pause", value: .flag(true))),
                (.zero, .propertyChange(name: "paused-for-cache", value: .flag(false))),
                (.zero, .propertyChange(name: "volume", value: .double(80))),
                (.zero, .propertyChange(name: "mute", value: .flag(true))),
                (.zero, .propertyChange(name: "hwdec-current", value: .string("videotoolbox"))),
                (.zero, .propertyChange(name: "track-list", value: .array([.map(["type": .string("audio"), "id": .int64(1), "ff-index": .int64(1)])]))),
                (.zero, .propertyChange(name: "chapter-list", value: .array([.map(["title": .string("Chapter 1"), "time": .double(0)]), .map(["time": .double(61.5)])]))),
                (.zero, .videoReconfig(gamma: "pq")),
                (.zero, .videoReconfig(gamma: nil)),
                (.zero, .propertyChange(name: "duration", value: .none)),
            ])) { out.append($0) }
            var summary: [String] = []
            for event in out.all {
                switch event {
                case .duration(let ms): summary.append("duration:\(ms)")
                case .paused(let p): summary.append("paused:\(p)")
                case .buffering(let b): summary.append("buffering:\(b)")
                case .volume(let v): summary.append("volume:\(v)")
                case .muted(let m): summary.append("muted:\(m)")
                case .hwdec(let h): summary.append("hwdec:\(h)")
                case .tracks(let t): summary.append("tracks:\(t.map { "\($0.kind.rawValue)\($0.engineID)@\($0.streamIndex ?? -1)" })")
                case .chapters(let c): summary.append("chapters:\(c.map { "\($0.title ?? "-")@\($0.startMs)" })")
                case .videoReconfig(let gamma): summary.append("gamma:\(gamma)")
                case .fileLoaded: summary.append("loaded")
                default: summary.append("other")
                }
            }
            #expect(summary == [
                "loaded", "duration:9500", "tracks:[\"video1@0\"]",
                "duration:10000", "paused:true", "buffering:false", "volume:80.0", "muted:true", "hwdec:videotoolbox",
                "tracks:[\"audio1@1\"]", "chapters:[\"Chapter 1@0\", \"-@61500\"]", "gamma:pq",
            ])
        }

        /// Log lines are masked: tokens in URLs and the auth header values of the
        /// current title never reach the log.
        @Test func logLinesAreRedacted() {
            let loop = MPVEventLoop(live: MPVLiveState(), now: { .now })
            loop.secrets = ["MediaBrowser Token=\"abc123\""]
            let line = loop.redact("Opening https://srv/Videos/1/stream?api_key=abc123&Static=true with MediaBrowser Token=\"abc123\"")
            #expect(!line.contains("abc123"))
            #expect(line.contains("api_key=***"))
            #expect(line.contains("<redacted>"))
        }
    }
}

// MARK: - Engine (fake core)

extension MPVEngineTests {
    @Suite struct FakeCore {
        /// R-T10-1: `send` and `apply` validate and return at once; the libmpv
        /// calls happen later, on the engine's queue, never on the caller's
        /// thread (the main thread must never wait on mpv). The fake core blocks
        /// every call until the gate opens: had `send` called it, `send` would
        /// still be waiting.
        @Test @MainActor func sendAndApplyNeverCallLibmpvOnTheCallingThread() async throws {
            let gate = DispatchSemaphore(value: 0)
            let client = FakeClient(gate: gate)
            let engine = MPVEngine(client: client)
            let before = ContinuousClock.now
            try engine.send(.setVolume(500))
            try engine.send(.setSpeed(0.1))
            try engine.send(.seekRelative(ms: -10_000))
            try engine.send(.selectTrack(.sub, engineID: nil))
            engine.apply(settings: Settings(), playing: nil, pip: true)
            #expect(ContinuousClock.now - before < .seconds(1), "returned without waiting for the core")
            #expect(client.calls.isEmpty)
            for _ in 0..<64 { gate.signal() }
            await engine.idle()
            let calls = client.calls
            #expect(!calls.isEmpty)
            #expect(calls.allSatisfy { !$0.onMain })
            #expect(calls.contains(FakeClient.Call(op: "set", name: "volume", value: .double(150), onMain: false)), "volume clamped to 0…150")
            #expect(calls.contains(FakeClient.Call(op: "set", name: "speed", value: .double(0.25), onMain: false)), "speed clamped to 0.25…4")
            #expect(calls.contains(FakeClient.Call(op: "command", name: "seek -10.000 relative", value: nil, onMain: false)))
            #expect(calls.contains(FakeClient.Call(op: "set", name: "sid", value: .string("no"), onMain: false)))
            #expect(calls.contains { $0.name == "sub-scale" && $0.value == .double(Settings().subtitles.scale * 2.2) })
            engine.shutdown()
            await engine.idle()
        }

        /// Fill (a pinch on iPhone and iPad) is mpv's `panscan`: 1.0 crops the black bars, 0.0 shows the whole picture.
        @Test @MainActor func setFillSetsPanscan() async throws {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            try engine.send(.setFill(true))
            try engine.send(.setFill(false))
            await engine.idle()
            #expect(client.calls.filter { $0.name == "panscan" }.map(\.value) == [.double(1), .double(0)])
            #expect(client.calls.allSatisfy { !$0.onMain })
            engine.shutdown()
            await engine.idle()
        }

        @Test @MainActor func invalidValuesAndAStoppedEngineThrow() async {
            let engine = MPVEngine(client: FakeClient())
            #expect(throws: FlickError.self) { try engine.send(.setVolume(.nan)) }
            #expect(throws: FlickError.self) { try engine.send(.setSpeed(.infinity)) }
            engine.shutdown()
            #expect(throws: FlickError.self) { try engine.send(.togglePause) }
            let target = StreamTarget(url: URL(string: "https://srv/v")!)
            #expect(throws: FlickError.self) { try engine.load(EngineLoad(target: target, startMs: 0, decision: decision(), settings: Settings())) }
            await engine.idle()
        }

        /// `load`: the per-file options and `http-header-fields` (a node array),
        /// `pause=false`, then `loadfile <url> replace -1 start=<s>`; external
        /// subtitles only after `file-loaded`. The applied options hide the headers.
        @Test @MainActor func loadSetsOptionsThenUnpausesThenLoadsAndAddsSubtitlesAfterwards() async throws {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            let sub = ExternalSubtitle(streamIndex: 5, url: URL(string: "https://srv/sub.srt")!, title: "English", language: "eng")
            let target = StreamTarget(url: URL(string: "https://srv/v.mkv")!, headers: ["Authorization": "MediaBrowser Token=\"abc\", Client=\"Flick\""], externalSubtitles: [sub])
            try engine.load(EngineLoad(target: target, startMs: 61_500, decision: decision(), settings: Settings()))
            #expect(engine.appliedOptions.contains(AppliedOption(name: "http-header-fields", value: "<redacted>")))
            #expect(!engine.appliedOptions.contains { $0.value.contains("abc") })
            await engine.idle()
            let calls = client.calls
            let headers = try #require(calls.firstIndex { $0.name == "http-header-fields" })
            #expect(calls[headers].value == .array([.string("Authorization: MediaBrowser Token=\"abc\", Client=\"Flick\"")]))
            let unpause = try #require(calls.lastIndex { $0.name == "pause" })
            #expect(calls[unpause].value == .flag(false))
            let loadfile = try #require(calls.firstIndex { $0.op == "command" && $0.name.hasPrefix("loadfile") })
            #expect(calls[loadfile].name == "loadfile https://srv/v.mkv replace -1 start=61.500")
            #expect(headers < unpause && unpause < loadfile)
            #expect(!calls.contains { $0.name.hasPrefix("sub-add") }, "not before file-loaded")
            let reply = try #require(client.replyID(of: "loadfile"))
            client.push([.commandReply(id: reply, error: nil, result: .map(["playlist_entry_id": .int64(7)])), .startFile(entryID: 7), .fileLoaded])
            await engine.idle()
            #expect(client.calls.last?.name == "sub-add https://srv/sub.srt auto English eng")
            engine.shutdown()
            await engine.idle()
            #expect(client.calls.allSatisfy { !$0.onMain })
        }

        /// R-T10-1 review M4: subtitles belong to their own `loadfile`. The
        /// first title can still finish opening after the second is queued;
        /// it gets its own subtitles, the second gets its own at its load, and
        /// a title replaced before it ever starts gets none.
        @Test @MainActor func backToBackLoadsKeepEachTitlesSubtitles() async throws {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            func title(_ name: String) -> EngineLoad {
                let sub = ExternalSubtitle(streamIndex: 3, url: URL(string: "https://srv/\(name).srt")!, title: name, language: "eng")
                return EngineLoad(target: StreamTarget(url: URL(string: "https://srv/\(name).mkv")!, externalSubtitles: [sub]), startMs: 0, decision: decision(), settings: Settings())
            }
            try engine.load(title("a"))
            try engine.load(title("b"))
            try engine.load(title("c"))
            await engine.idle()
            let a = try #require(client.replyID(of: "loadfile https://srv/a.mkv"))
            let b = try #require(client.replyID(of: "loadfile https://srv/b.mkv"))
            let c = try #require(client.replyID(of: "loadfile https://srv/c.mkv"))
            let entry = { (n: Int64) in MPVNode.map(["playlist_entry_id": .int64(n)]) }
            client.push([
                .commandReply(id: a, error: nil, result: entry(1)),
                .startFile(entryID: 1),
                .commandReply(id: b, error: nil, result: entry(2)),
                .commandReply(id: c, error: nil, result: entry(3)),
                .fileLoaded,
            ])
            await engine.idle()
            #expect(client.subtitleAdds == ["sub-add https://srv/a.srt auto a eng"], "the first file gets its own subtitles, not the queued title's")
            // `b` is replaced before it ever starts; `c` loads.
            client.push([.endFile(reason: .stop, error: nil), .startFile(entryID: 3), .fileLoaded])
            await engine.idle()
            #expect(client.subtitleAdds == ["sub-add https://srv/a.srt auto a eng", "sub-add https://srv/c.srt auto c eng"])
            // A stop forgets what is pending: a later load of the same entry adds nothing.
            try engine.load(title("d"))
            await engine.idle()
            let d = try #require(client.replyID(of: "loadfile https://srv/d.mkv"))
            engine.stop()
            client.push([.commandReply(id: d, error: nil, result: entry(4)), .startFile(entryID: 4), .fileLoaded])
            await engine.idle()
            #expect(client.subtitleAdds.count == 2)
            engine.shutdown()
            await engine.idle()
            #expect(client.calls.allSatisfy { !$0.onMain })
        }

        /// R-T10-1 review M1: `stop`, `shutdown` and the background / foreground
        /// switch (`vid=no` / `vid=auto`) also reach the core off main, in order.
        @Test @MainActor func stopShutdownAndBackgroundRunOffMain() async {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            engine.enterBackground()
            engine.enterForeground()
            engine.stop()
            engine.shutdown()
            await engine.idle()
            let calls = client.calls
            #expect(calls.map { "\($0.op) \($0.name)" } == ["set vid", "set vid", "command stop", "command quit"])
            #expect(calls.map(\.value) == [.string("no"), .string("auto"), nil, nil])
            #expect(calls.allSatisfy { !$0.onMain })
            engine.enterBackground()
            await engine.idle()
            #expect(client.calls.count == 4, "nothing after shutdown")
        }

        /// R-F-1 / R-F-2: every load verifies certificates before its auth
        /// headers go out, with the engine's roots where it has them (iOS,
        /// tvOS), and sets the proxy; Technical Details never shows the
        /// proxy's credentials.
        @Test @MainActor func loadsVerifyCertificatesAndHideProxyCredentials() async throws {
            let client = FakeClient()
            let roots = URL(filePath: "/app/Certificates/cacert.pem")
            let engine = MPVEngine(client: client, trustAnchors: roots)
            var settings = Settings()
            settings.network.proxy = "http://me:s3cret@proxy.lan:3128"
            try engine.load(EngineLoad(target: StreamTarget(url: URL(string: "https://srv/v.mkv")!, headers: ["X-Emby-Token": "t0k"]), startMs: 0, decision: decision(), settings: settings))
            await engine.idle()
            let names = client.calls.map(\.name)
            let verify = try #require(names.firstIndex(of: "tls-verify"))
            let load = try #require(names.firstIndex { $0.hasPrefix("loadfile") })
            #expect(verify < load, "verification is set before the file opens")
            #expect(client.calls[verify].value == .flag(true))
            #if os(macOS)
            #expect(!names.contains("tls-ca-file"), "macOS: the system's trust settings")
            #else
            #expect(client.calls.first { $0.name == "tls-ca-file" }?.value == .string("/app/Certificates/cacert.pem"))
            #endif
            #expect(engine.appliedOptions.first { $0.name == "tls-verify" }?.value == "yes")
            #expect(engine.appliedOptions.first { $0.name == "http-proxy" }?.value == "http://<redacted>@proxy.lan:3128")
            #expect(!engine.appliedOptions.contains { $0.value.contains("s3cret") })
            engine.shutdown()
        }

        /// Review minor 2: an engine made while the app is in the background
        /// (iOS, tvOS: the next episode while only audio plays) starts
        /// without video, after the core is attached, and gets it back in
        /// the foreground.
        @Test @MainActor func anEngineMadeInTheBackgroundStartsWithoutVideo() async {
            let client = FakeClient()
            let engine = MPVEngine(client: client, inBackground: true)
            await engine.idle()
            #expect(client.calls.map { "\($0.op) \($0.name)" } == ["set vid"])
            #expect(client.calls.map(\.value) == [.string("no")])
            engine.enterForeground()
            await engine.idle()
            #expect(client.calls.last?.value == .string("auto"))
            let foreground = FakeClient()
            let other = MPVEngine(client: foreground)
            await other.idle()
            #expect(foreground.calls.isEmpty, "in the foreground, nothing")
            engine.shutdown()
            other.shutdown()
        }

        /// The session's runtime corrections (`handle` in session.rs): the
        /// corrected video target, and the PCM fallback (`audio-spdif=`,
        /// `audio-exclusive`, `ao-reload`), off main; `appliedOptions` follows.
        @Test @MainActor func runtimeCorrectionsReachTheCoreOffMain() async throws {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            try engine.load(EngineLoad(target: StreamTarget(url: URL(string: "https://srv/v.mkv")!), startMs: 0, decision: decision(), settings: Settings()))
            await engine.idle()
            let before = client.calls.count
            let hdr = DisplayCapabilities(id: "1", name: "XDR", isPrimary: true, width: 3024, height: 1964, hdr: .active(maxLuminance: 1600, minLuminance: nil, maxFullFrameLuminance: nil))
            engine.correctVideoOutput(.hdrPassthrough(format: "HDR10"), display: hdr)
            engine.fallBackToPCM(exclusive: true)
            await engine.idle()
            let calls = Array(client.calls.dropFirst(before))
            #expect(calls.map { "\($0.op) \($0.name)" } == [
                "set target-colorspace-hint", "set target-prim", "set target-trc", "set target-peak",
                "set audio-spdif", "set audio-exclusive", "command ao-reload",
            ])
            #expect(calls.map(\.value) == [.string("yes"), .string("bt.2020"), .string("pq"), .double(1600), .string(""), .flag(true), nil])
            #expect(calls.allSatisfy { !$0.onMain })
            #expect(engine.appliedOptions.contains(AppliedOption(name: "target-trc", value: "pq")))
            #expect(engine.appliedOptions.contains(AppliedOption(name: "audio-spdif", value: "(empty)")))
            engine.shutdown()
            await engine.idle()
        }

        /// `stats()` answers from the cache and starts one asynchronous refresh;
        /// a call while it is in flight starts none. Values arrive with the replies.
        @Test @MainActor func statsRefreshesAreCoalesced() async {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            let gets = { client.calls.filter { $0.op == "get" }.count }
            #expect(engine.stats() == LiveStats(), "first call: nothing measured yet")
            #expect(engine.stats() == LiveStats())
            await engine.idle()
            #expect(gets() == MPVStats.properties.count, "one refresh for two calls")
            var replies: [MPVRawEvent] = MPVStats.properties.map { .getPropertyReply(id: MPVStats.replyID, name: $0, value: nil, error: "property unavailable") }
            replies[0] = .getPropertyReply(id: MPVStats.replyID, name: "hwdec-current", value: .string("videotoolbox"), error: nil)
            replies[1] = .getPropertyReply(id: MPVStats.replyID, name: "video-params", value: .map(["w": .int64(1920), "h": .int64(1080), "gamma": .string("pq"), "primaries": .string("bt.2020"), "pixelformat": .string("p010")]), error: nil)
            #expect(MPVStats.properties.prefix(2) == ["hwdec-current", "video-params"])
            client.push(replies)
            await engine.idle()
            let stats = engine.stats()
            #expect(stats.hwdec == "videotoolbox")
            #expect(stats.videoIn == VideoParams(width: 1920, height: 1080, pixelFormat: "p010", primaries: "bt.2020", gamma: "pq"))
            await engine.idle()
            #expect(gets() == 2 * MPVStats.properties.count, "the next call refreshes again")
            engine.shutdown()
            await engine.idle()
            #expect(client.calls.allSatisfy { !$0.onMain })
        }

        /// R-T16-2: a new drawable size reaches the core off main as a nudged
        /// `video-aspect-override`, given back once the VO shows it; a pause
        /// during the cycle asks for a redraw; the next load gives the option
        /// back first.
        @Test @MainActor func aLayerResizeReconfiguresTheVideoOutputOffMain() async throws {
            let client = FakeClient()
            let engine = MPVEngine(client: client)
            let aspects = { client.calls.filter { $0.name == "video-aspect-override" }.map(\.value) }
            let full = MPVNode.map(["w": .int64(1920), "h": .int64(1080), "dw": .int64(1920), "dh": .int64(1080), "par": .double(1)])
            let nudged = MPVNode.map(["w": .int64(1920), "h": .int64(1080), "dw": .int64(1921), "dh": .int64(1080), "par": .double(1921.0 / 1920)])
            client.push([.videoReconfig(gamma: "bt.1886", shape: MPVResizeSync.Shape(videoOutParams: full))])
            engine.metalLayer.drawableSize = CGSize(width: 1000, height: 1600)
            engine.metalLayer.drawableSize = CGSize(width: 1000, height: 1600)
            await engine.idle()
            #expect(aspects() == [.string(String(format: "%.9f", 1921.0 / 1080))], "one cycle for one new size")
            client.push([.propertyChange(name: "pause", value: .flag(true))])
            await engine.idle()
            #expect(client.calls.contains { $0.name == "seek 0 relative+exact" }, "paused mid-cycle: a redraw")
            client.push([.videoReconfig(gamma: "bt.1886", shape: MPVResizeSync.Shape(videoOutParams: nudged))])
            await engine.idle()
            #expect(aspects().last == .string("no"), "given back")
            engine.metalLayer.drawableSize = CGSize(width: 1600, height: 900)
            await engine.idle()
            #expect(aspects().count == 2, "waits for the give-back to show")
            try engine.load(EngineLoad(target: StreamTarget(url: URL(string: "https://srv/v.mkv")!), startMs: 0, decision: decision(), settings: Settings()))
            await engine.idle()
            #expect(aspects().last == .string("no"), "the next file starts from mpv's own aspect")
            #expect(client.calls.allSatisfy { !$0.onMain })
            engine.shutdown()
            await engine.idle()
        }

        /// `decoder-list` vs `Probes.softwareVideoCodecs`: what mpv lacks becomes a
        /// capability note.
        @Test func decoderListMismatchBecomesANote() {
            let list = MPVNode.array(["h264", "hevc", "vp9", "vp8", "mpeg2video", "mpeg4", "msmpeg4v3"].map { .map(["codec": .string($0), "driver": .string($0)]) })
            let note = MPVDecoders.note(decoderList: list, expected: [.h264, .hevc, .av1, .vp9, .vc1])
            #expect(note == "mpv's decoder-list lacks AV1, VC-1, which the capability report lists as software decoders.")
            #expect(MPVDecoders.note(decoderList: list, expected: [.h264, .vp9]) == nil)
            #expect(MPVDecoders.note(decoderList: .none, expected: [.h264]) == "mpv's decoder-list could not be read; software decoders are assumed from the build.")
        }
    }
}

// MARK: - libmpv (FLICK_MPV_TESTS=1, macOS host)

#if os(macOS)
/// Task 1's sample media, written by `scripts/make-sample-media.swift` into a
/// fresh temporary folder (one source of truth for the media: the script).
private func makeSampleMedia() async throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "flick-mpv-\(UUID().uuidString)", directoryHint: .isDirectory)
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

/// Plays `file` on a real core (`vo=null`, `ao=null`) and collects its events until `done` or 30 s.
@MainActor private func play(_ file: URL, subtitles: [ExternalSubtitle] = [], until done: @escaping @Sendable ([EngineEvent]) -> Bool) async throws -> [EngineEvent] {
    var settings = Settings()
    settings.advanced.extraMPVOptions = [MPVOption(name: "vo", value: "null"), MPVOption(name: "ao", value: "null")]
    let engine = MPVEngine(settings: settings)
    let out = Collected()
    let consumer = Task { for await event in engine.events { out.append(event) } }
    try engine.load(EngineLoad(target: StreamTarget(url: file, externalSubtitles: subtitles), startMs: 0, decision: decision(), settings: settings))
    let deadline = ContinuousClock.now + .seconds(30)
    while !done(out.all), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    engine.shutdown()
    await consumer.value
    return out.all
}

/// A local HTTPS server over `root` (R-F-1): `python3 -I` with Python's own
/// `ssl`, on 127.0.0.1 and a free port, its certificate signed by a CA made
/// for the test (so it is valid for 127.0.0.1, but trusted by nobody until
/// that CA is given). Stopped by `stop()`.
private final class LocalHTTPSServer: @unchecked Sendable {
    let url: URL
    let caFile: URL
    private let process: Process

    init(serving root: URL) async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "flick-tls-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func path(_ name: String) -> String { dir.appending(path: name).path(percentEncoded: false) }
        try Data("subjectAltName=IP:127.0.0.1\nbasicConstraints=CA:FALSE\n".utf8).write(to: dir.appending(path: "ext.cnf"))
        try Data("basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n".utf8).write(to: dir.appending(path: "ca.cnf"))
        for args in [
            ["req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", path("ca.key"), "-out", path("ca.csr"), "-subj", "/CN=Flick Test CA"],
            ["x509", "-req", "-in", path("ca.csr"), "-signkey", path("ca.key"), "-out", path("ca.pem"), "-days", "2", "-extfile", path("ca.cnf")],
            ["req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", path("srv.key"), "-out", path("srv.csr"), "-subj", "/CN=127.0.0.1"],
            ["x509", "-req", "-in", path("srv.csr"), "-CA", path("ca.pem"), "-CAkey", path("ca.key"), "-CAcreateserial", "-out", path("srv.pem"), "-days", "2", "-extfile", path("ext.cnf")],
        ] {
            let status = try await Self.run("/usr/bin/openssl", args)
            try #require(status == 0, "openssl \(args[0]) failed")
        }
        let script = dir.appending(path: "serve.py")
        try Data(Self.script.utf8).write(to: script)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-I", script.path(percentEncoded: false), path("srv.pem"), path("srv.key"), root.path(percentEncoded: false)]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        // The first line is the port.
        let port: Int = try await withCheckedThrowingContinuation { c in
            DispatchQueue.global().async {
                var line = Data()
                while let byte = try? out.fileHandleForReading.read(upToCount: 1), let b = byte.first, b != 10 { line.append(b) }
                if let port = Int(String(decoding: line, as: UTF8.self)) { c.resume(returning: port) } else { c.resume(throwing: CocoaError(.fileReadCorruptFile)) }
            }
        }
        self.process = process
        self.url = URL(string: "https://127.0.0.1:\(port)/")!
        self.caFile = dir.appending(path: "ca.pem")
    }

    func stop() {
        process.terminate()
        process.waitUntilExit()
    }

    private static func run(_ tool: String, _ args: [String]) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { c in
            process.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { c.resume(throwing: error) }
        }
    }

    private static let script = """
        import functools, http.server, ssl, sys
        cert, key, root = sys.argv[1], sys.argv[2], sys.argv[3]
        class Quiet(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *args):
                pass
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=root))
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
        print(server.server_address[1], flush=True)
        server.serve_forever()
        """
}

/// Plays `url` on a real core (`vo=null`, `ao=null`) with `settings` (its
/// network policy), until it starts playing or fails, or 30 s.
@MainActor private func open(_ url: URL, settings given: Settings, extra: [MPVOption] = []) async throws -> [EngineEvent] {
    var settings = given
    settings.advanced.extraMPVOptions = [MPVOption(name: "vo", value: "null"), MPVOption(name: "ao", value: "null")] + extra
    let engine = MPVEngine(settings: settings)
    let out = Collected()
    let consumer = Task { for await event in engine.events { out.append(event) } }
    try engine.load(EngineLoad(target: StreamTarget(url: url, headers: ["X-Emby-Token": "secret-token"]), startMs: 0, decision: decision(), settings: settings))
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline, !out.all.contains(where: { if case .endFileError = $0 { true } else if case .duration = $0 { true } else { false } }) {
        try await Task.sleep(for: .milliseconds(50))
    }
    engine.shutdown()
    await consumer.value
    return out.all
}

private func opened(_ events: [EngineEvent]) -> Bool {
    events.contains { if case .duration = $0 { true } else { false } } && !refused(events)
}

private func refused(_ events: [EngineEvent]) -> Bool {
    events.contains { if case .endFileError = $0 { true } else { false } }
}

private func audioTrack(_ events: [EngineEvent]) -> Track? {
    events.compactMap { if case .tracks(let t) = $0 { t.first { $0.kind == .audio } } else { nil } }.last
}

private let mpvTests = ProcessInfo.processInfo.environment["FLICK_MPV_TESTS"] != nil

extension MPVEngineTests {
    @Suite(.serialized) struct Core {
        /// The build decodes every codec the capability report lists, so a
        /// started engine produces no `decoder-list` note. Off main, as every
        /// synchronous `MPVHandle` call.
        @Test(.enabled(if: mpvTests)) func decoderListCoversTheReportedSoftwareCodecs() throws {
            #expect(!Thread.isMainThread)
            let handle = try MPVHandle.create(options: [("vo", "null"), ("ao", "null"), ("config", "no"), ("load-scripts", "no")])
            try handle.initialize()
            let list = try #require(handle.property("decoder-list"))
            #expect(MPVDecoders.note(decoderList: list, expected: Probes.softwareVideoCodecs) == nil)
        }

        /// R-T10-1 review I1: on macOS (which has Lua) every init option exists,
        /// so `create` sets them all and tolerates no "option not found".
        @Test(.enabled(if: mpvTests)) func createSetsEveryInitOptionOnMacOS() throws {
            #expect(!Thread.isMainThread)
            let handle = try MPVHandle.create(options: MPVOptions.initOptions(extra: [], fontsDir: nil))
            #expect(handle.skippedOptions.isEmpty)
        }

        /// An external subtitle reaches mpv after `file-loaded` and is found by its URL.
        @Test(.enabled(if: mpvTests)) @MainActor func externalSubtitleIsAddedAfterLoad() async throws {
            let dir = try await makeSampleMedia()
            defer { try? FileManager.default.removeItem(at: dir) }
            let srt = dir.appending(path: "ext.srt")
            try Data("1\n00:00:00,000 --> 00:00:05,000\nHello\n".utf8).write(to: srt)
            let url = srt.absoluteString
            let sub = ExternalSubtitle(streamIndex: 9, url: srt, title: "Ext", language: "eng")
            let events = try await play(dir.appending(path: "sdr-h264.mp4"), subtitles: [sub]) { events in
                events.contains { if case .tracks(let t) = $0 { MPVTracks.engineID(in: t, kind: .sub, streamIndex: nil, externalURL: url) != nil } else { false } }
            }
            let lists: [[Track]] = events.compactMap { if case .tracks(let t) = $0 { t } else { nil } }
            let tracks = lists.last ?? []
            #expect(MPVTracks.engineID(in: tracks, kind: .sub, streamIndex: nil, externalURL: url) != nil, "\(tracks.filter { $0.kind == .sub })")
        }

        @Test(.enabled(if: mpvTests)) @MainActor func mpvOpensTheSampleFileAndReportsDuration() async throws {
            let dir = try await makeSampleMedia()
            defer { try? FileManager.default.removeItem(at: dir) }
            let events = try await play(dir.appending(path: "sdr-h264.mp4")) { events in
                audioTrack(events) != nil && events.contains { if case .duration = $0 { true } else { false } }
            }
            let loaded = try #require(events.firstIndex { if case .fileLoaded = $0 { true } else { false } })
            let durations = events.compactMap { if case .duration(let ms) = $0 { ms } else { nil } }
            let duration = try #require(durations.last)
            #expect(abs(duration - 10_000) <= 100, "\(duration) ms")
            let firstTracks = try #require(events.firstIndex { if case .tracks(let t) = $0 { !t.isEmpty } else { false } })
            #expect(loaded <= firstTracks)
            #expect(audioTrack(events)?.streamIndex == 1)
            #expect(events.contains { if case .shutdown = $0 { true } else { false } })
            #expect(!events.contains { if case .endFileError = $0 { true } else { false } })
        }

        @Test(.enabled(if: mpvTests)) @MainActor func mpvReportsPQOnTheHDR10Sample() async throws {
            let dir = try await makeSampleMedia()
            defer { try? FileManager.default.removeItem(at: dir) }
            let events = try await play(dir.appending(path: "hdr10-hevc.mp4")) { events in
                events.contains { if case .videoReconfig = $0 { true } else { false } }
            }
            let gammas = events.compactMap { if case .videoReconfig(let g) = $0 { g } else { nil } }
            #expect(gammas.first == "pq", "\(gammas)")
        }

        /// The picture follows its layer (R-T16-2): mpv's moltenvk context
        /// reads the layer's size only when the VO is configured, so a later
        /// resize (a rotation, a window resized or going full screen) must
        /// make the engine configure it again, playing and paused. Real VO
        /// (`gpu-next` on MoltenVK) into the engine's offscreen layer;
        /// `osd-dimensions` is mpv's view of its output size. The picture
        /// has its own aspect again afterwards and the title never stopped.
        @Test(.enabled(if: mpvTests)) @MainActor func theVideoOutputFollowsALayerResize() async throws {
            let dir = try await makeSampleMedia()
            defer { try? FileManager.default.removeItem(at: dir) }
            var settings = Settings()
            settings.advanced.extraMPVOptions = [MPVOption(name: "ao", value: "null"), MPVOption(name: "loop-file", value: "inf")]
            let engine = MPVEngine(settings: settings)
            let out = Collected()
            let consumer = Task { for await event in engine.events { out.append(event) } }
            func resize(_ w: Int, _ h: Int) {
                engine.metalLayer.contentsScale = 1
                engine.metalLayer.frame = CGRect(x: 0, y: 0, width: w, height: h)
                engine.metalLayer.drawableSize = CGSize(width: w, height: h)
            }
            func output() async -> [Int] {
                let dims = await engine.property("osd-dimensions")
                return [dims?["w"]?.asInt ?? 0, dims?["h"]?.asInt ?? 0]
            }
            /// The VO's display width and pixel aspect.
            func shape() async -> [Double] {
                let params = await engine.property("video-out-params")
                return [Double(params?["dw"]?.asInt ?? 0), params?["par"]?.asDouble ?? 0]
            }
            /// Polls until `ok` or 10 s; returns the last value read.
            func wait<T: Sendable>(_ read: () async -> T, until ok: (T) -> Bool) async throws -> T {
                let deadline = ContinuousClock.now + .seconds(10)
                var value = await read()
                while !ok(value), ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(50))
                    value = await read()
                }
                return value
            }

            resize(640, 360)
            try engine.load(EngineLoad(target: StreamTarget(url: dir.appending(path: "sdr-h264.mp4")), startMs: 0, decision: decision(), settings: settings))
            #expect(try await wait(output) { $0 == [640, 360] } == [640, 360], "at load")

            resize(1000, 1600)
            #expect(try await wait(output) { $0 == [1000, 1600] } == [1000, 1600], "after a resize while playing")
            #expect(try await wait(shape) { $0 == [1920, 1] } == [1920, 1], "the picture's own aspect again")
            // A live resize: sizes in a burst, the last one wins.
            for (w, h) in [(800, 600), (1200, 700), (1024, 768)] { resize(w, h) }
            #expect(try await wait(output) { $0 == [1024, 768] } == [1024, 768], "after a burst of resizes")

            try engine.send(.setPause(true))
            #expect(try await wait({ engine.liveTiming()?.paused }) { $0 == true } == true)
            for (w, h) in [(1600, 900), (900, 1600)] {
                resize(w, h)
                #expect(try await wait(output) { $0 == [w, h] } == [w, h], "after a resize while paused")
            }
            #expect(try await wait(shape) { $0 == [1920, 1] } == [1920, 1], "the picture's own aspect again")

            engine.shutdown()
            await consumer.value
            #expect(!out.all.contains { if case .endFileError = $0 { true } else { false } }, "\(out.all)")
        }

        /// R-F-1: mpv checks the server's certificate before it sends the
        /// auth headers, as `HTTPClient` does. A server whose certificate no
        /// trusted CA signed is refused; *Allow invalid certificates* (the
        /// explicit opt-in) plays it; the same server plays with
        /// verification on once its CA is trusted (`tls-ca-file`, the
        /// mechanism iOS and tvOS use with the bundled Mozilla roots).
        @Test(.enabled(if: mpvTests)) @MainActor func httpsIsVerifiedUnlessInvalidCertificatesAreAllowed() async throws {
            let dir = try await makeSampleMedia()
            defer { try? FileManager.default.removeItem(at: dir) }
            let server = try await LocalHTTPSServer(serving: dir)
            defer { server.stop() }
            let file = server.url.appending(path: "sdr-h264.mp4")

            let verified = try await open(file, settings: Settings())
            #expect(refused(verified), "an untrusted certificate is refused: \(verified)")
            #expect(!verified.contains { if case .duration = $0 { true } else { false } })

            var lax = Settings()
            lax.network.allowInvalidCertificates = true
            let allowed = try await open(file, settings: lax)
            #expect(opened(allowed), "the opt-in plays it: \(allowed)")

            let trusted = try await open(file, settings: Settings(), extra: [MPVOption(name: "tls-ca-file", value: server.caFile.path(percentEncoded: false))])
            #expect(opened(trusted), "verified against a trusted CA, it plays: \(trusted)")
        }

        /// A core that never opens a file still starts and shuts down cleanly, and
        /// a missing file ends on an error (the session's "could not play" path).
        @Test(.enabled(if: mpvTests)) @MainActor func missingFileEndsOnAnError() async throws {
            let events = try await play(URL(filePath: "/nonexistent/flick.mp4")) { events in
                events.contains { if case .endFileError = $0 { true } else { false } }
            }
            #expect(events.contains { if case .endFileError = $0 { true } else { false } })
        }
    }
}
#endif
