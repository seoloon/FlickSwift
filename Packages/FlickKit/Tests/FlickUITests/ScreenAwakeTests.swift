import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickStorage
import FlickPlayback
import FlickCapabilities
import FlickTestSupport
@testable import FlickPlayer
@testable import FlickUI

// R-C4-6: playback keeps the screen awake (no screensaver mid-film), over a
// real `PlayerModel` and `PlayerSession` with a fake backend for the idle
// timer / power activity.

@MainActor private final class FakeBackend: ScreenAwakeBackend {
    private(set) var awake = false
    private(set) var calls: [Bool] = []
    func set(awake: Bool) {
        self.awake = awake
        calls.append(awake)
    }
}

@MainActor private final class Routes: AirPlayRouteSource {
    var route: AirPlayRoute? { didSet { onChange?() } }
    var videoOnReceiver = false { didSet { onChange?() } }
    var onChange: (@MainActor () -> Void)?
    func watch(_ engine: (any PlayerEngine)?) {}
}

@MainActor @Suite struct ScreenAwakeTests {
    @MainActor private struct Fixture {
        let app: AppModel
        let model: PlayerModel
        let backend: FakeBackend
        let awake: ScreenAwake
        let engines: ScriptedEngines
        let provider: FakeProvider
        var engine: ScriptedEngine { engines.made.last! }
    }

    private static func report() -> CapabilityReport {
        let display = DisplayCapabilities(id: "1", name: "Display", isPrimary: true, width: 1920, height: 1080, refreshHz: 60, bitsPerColor: 8, hdr: .unsupported)
        let speakers = AudioDevice(id: "spk", name: "Speakers", connection: .builtin, channels: 2, passthrough: .notSupportedByPlatform(reason: "test"))
        return CapabilityReport(
            system: SystemCapabilities(os: .macOS, osVersion: "test", arch: "arm64", cpuThreads: 8),
            displays: [display],
            audio: AudioCapabilities(devices: [speakers], defaultDevice: "spk"),
            video: VideoCapabilities(hardwareDecoders: [HardwareDecoder(codec: .h264, profile: "test", maxBitDepth: 8, api: "videotoolbox")], hardwareProbeOK: true, softwareCodecs: Probes.softwareVideoCodecs),
            probedAt: Date(timeIntervalSince1970: 0)
        )
    }

    /// A player on `awake` (shared by two players for the two-holders test).
    private func fixture(awake shared: (ScreenAwake, FakeBackend)? = nil, routes: Routes? = nil) throws -> Fixture {
        let backend = shared?.1 ?? FakeBackend()
        let awake = shared?.0 ?? ScreenAwake(backend: backend)
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let source = MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/Videos/main/stream.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/Videos/main/stream.mkv?api_key=x")!)
            $0.item = MediaItem(id: main, kind: .movie, title: "Title", runtimeMs: 1_800_000)
        }
        let engines = ScriptedEngines()
        let clock = ManualClock()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-awake-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(
            paths: Paths(root: root), secrets: MemoryBackend(),
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: clock, catalog: app.catalog, audioSession: SilentAudioSession())
            }
        )
        let airPlay = routes.map { r in AirPlayCoordinator(session: app.player, routes: r, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }) }
        let model = PlayerModel(app: app, intent: PlayIntent(item: main, startMs: 0, lookForPrerolls: false), clock: clock, airPlay: airPlay, screenAwake: awake)
        return Fixture(app: app, model: model, backend: backend, awake: awake, engines: engines, provider: provider)
    }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    /// Opens the title and makes it play.
    private func play(_ f: Fixture) async {
        await f.app.catalog.add(f.provider)
        f.model.start()
        await until("load") { f.engines.made.last?.loads.count == 1 }
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 0))
        await until("playing") { f.model.phase == .playing }
    }

    @Test func playingKeepsTheScreenAwake() async throws {
        let f = try fixture()
        #expect(!f.backend.awake, "nothing plays yet")
        await play(f)
        #expect(f.backend.awake)
    }

    @Test func pausingLetsTheScreenSleep() async throws {
        let f = try fixture()
        await play(f)
        f.engine.emit(.paused(true))
        await until("paused") { f.model.phase == .paused }
        #expect(!f.backend.awake)
        f.engine.emit(.paused(false))
        await until("playing again") { f.model.phase == .playing }
        #expect(f.backend.awake)
    }

    @Test func rebufferingKeepsTheScreenAwake() async throws {
        let f = try fixture()
        await play(f)
        f.engine.emit(.buffering(true))
        await until("buffering") { f.model.phase == .buffering }
        #expect(f.backend.awake, "a stall after a seek must not let the display sleep")
        #expect(f.backend.calls == [true])
    }

    @Test func closingThePlayerAlwaysReleases() async throws {
        let playing = try fixture()
        await play(playing)
        playing.model.leave()
        #expect(!playing.backend.awake, "closed while playing")

        let paused = try fixture()
        await play(paused)
        paused.engine.emit(.paused(true))
        await until("paused") { paused.model.phase == .paused }
        paused.model.leave()
        #expect(!paused.backend.awake, "closed while paused")
    }

    @Test func twoHoldersReleaseOnlyWhenBothAreGone() async throws {
        let backend = FakeBackend()
        let awake = ScreenAwake(backend: backend)
        let a = try fixture(awake: (awake, backend))
        let b = try fixture(awake: (awake, backend))
        await play(a)
        await play(b)
        #expect(backend.awake)
        a.model.leave()
        #expect(backend.awake, "the other window still plays")
        a.model.leave()
        #expect(backend.awake, "a repeated close changes nothing")
        b.model.leave()
        #expect(!backend.awake)
        #expect(backend.calls == [true, false], "the backend is only told of changes")
    }

    @Test func airPlayLetsTheLocalScreenSleep() async throws {
        let routes = Routes()
        routes.route = AirPlayRoute(name: "Living Room")
        let f = try fixture(routes: routes)
        await play(f)
        #expect(f.backend.awake)
        routes.videoOnReceiver = true
        await until("casting") { f.model.casting != nil }
        #expect(!f.backend.awake)
        routes.videoOnReceiver = false
        await until("back here") { f.model.casting == nil }
        #expect(f.backend.awake)
    }
}
