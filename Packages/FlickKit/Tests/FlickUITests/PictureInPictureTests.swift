import Testing
import Foundation
import Observation
import Synchronization
import AVFoundation
import FlickCore
import FlickPlayback
import FlickCapabilities
import FlickTestSupport
import FlickStorage
#if os(macOS)
import AppKit
#endif
@testable import FlickPlayer
@testable import FlickUI

// Picture in Picture (task 17): `PiPController` over a real `PlayerSession`
// whose engines are scripted (the system player's carry a real
// `AVPlayerLayer` content source), with the system controller faked; and,
// on macOS, the mini player (`MiniPlayerWindow`), the desktop's
// `window_pip` (`DESK/app/src/commands/system.rs`).

@MainActor @Suite struct PictureInPictureTests {
    // MARK: Fixture

    /// The system's Picture in Picture for one content source: possible at
    /// once unless the test says otherwise; starting it says so.
    @MainActor final class FakeSystemPiP: SystemPictureInPicture {
        let source: PictureInPictureSource
        var onEvent: (@MainActor (PictureInPictureEvent) -> Void)?
        private(set) var starts = 0
        private(set) var stops = 0
        private(set) var isActive = false
        var isPossible: Bool { didSet { onEvent?(.possible(isPossible)) } }

        init(_ source: PictureInPictureSource, possible: Bool) {
            self.source = source
            isPossible = possible
        }

        func start() {
            starts += 1
            isActive = true
            onEvent?(.started)
        }

        func stop() {
            stops += 1
            isActive = false
            onEvent?(.stopped)
        }
    }

    @MainActor private final class Systems {
        var made: [FakeSystemPiP] = []
        var possible = true
    }

    @MainActor private struct Fixture {
        let session: PlayerSession
        let provider: FakeProvider
        let engines: ScriptedEngines
        let pip: PiPController
        let systems: Systems
        let item: ItemRef
        var engine: ScriptedEngine { engines.made.last! }
    }

    private static func mp4(audio: FlickCore.AudioCodec = .aac) -> MediaSource {
        MediaSource(
            id: "src", container: "mp4", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: audio, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
    }

    private static func mkv() -> MediaSource {
        var source = mp4()
        source.container = "mkv"
        return source
    }

    private static func report() -> CapabilityReport {
        let display = DisplayCapabilities(id: "1", name: "Display", isPrimary: true, width: 2556, height: 1179, refreshHz: 60, bitsPerColor: 8, hdr: .unsupported)
        let speakers = AudioDevice(id: "spk", name: "Speaker", connection: .builtin, channels: 2, passthrough: .notSupportedByPlatform(reason: "test"))
        return CapabilityReport(
            system: SystemCapabilities(os: .iOS, osVersion: "test", arch: "arm64", cpuThreads: 6),
            displays: [display],
            audio: AudioCapabilities(devices: [speakers], defaultDevice: "spk"),
            video: VideoCapabilities(hardwareDecoders: [HardwareDecoder(codec: .h264, profile: "test", maxBitDepth: 8, api: "videotoolbox")], hardwareProbeOK: true, softwareCodecs: Probes.softwareVideoCodecs),
            probedAt: Date(timeIntervalSince1970: 0)
        )
    }

    /// An iPhone (mpv cannot do Picture in Picture there: `MPVAbilities`).
    private func fixture(_ source: MediaSource) -> Fixture {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "movie")
        let url = URL(string: "https://srv/Videos/movie/stream.\(source.container ?? "mkv")")!
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: item, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: url, headers: [:], tokenizedURL: URL(string: "\(url.absoluteString)?api_key=x")!)
            $0.item = MediaItem(id: item, kind: .movie, title: "Film", originalLanguage: "en")
        }
        let engines = ScriptedEngines()
        let report = Self.report()
        let session = PlayerSession(engines: engines, capabilities: CapabilityManager(probe: { report }), clock: ManualClock(), os: .iOS, audioSession: SilentAudioSession())
        let systems = Systems()
        let pip = PiPController(session: session, supported: true) { source in
            let made = FakeSystemPiP(source, possible: systems.possible)
            systems.made.append(made)
            return made
        }
        return Fixture(session: session, provider: provider, engines: engines, pip: pip, systems: systems, item: item)
    }

    /// Plays the title and has the engine start it at `position`.
    private func play(_ f: Fixture, purpose: PlaybackPurpose = .local, settings: Settings = Settings(), at position: Int) async throws {
        try await f.session.play(PlayRequest(item: f.item), provider: f.provider, settings: settings, displayID: "1", purpose: purpose)
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: position))
        await until("playing") { f.session.snapshot.phase == .playing && f.session.snapshot.positionMs == position }
    }

    /// A player model over a throwaway app (the mini player only reads and
    /// sets its window flags).
    private func playerModel() throws -> PlayerModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-pip-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend(), capabilities: CapabilityManager(probe: { report }), makeSession: { app in
            PlayerSession(engines: ScriptedEngines(), capabilities: app.capabilities, catalog: app.catalog, audioSession: SilentAudioSession())
        })
        ScreenAwake.silenceForTests()
        return PlayerModel(app: app, intent: PlayIntent(item: ItemRef(server: ServerID(), key: "movie"), startMs: 0, lookForPrerolls: false))
    }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    // MARK: System Picture in Picture

    /// The engine playing has a content source (the system player's layer):
    /// Picture in Picture starts on it directly, nothing is relaunched.
    @Test func pipUsesTheEngineSourceWhenThereIsOne() async throws {
        let f = fixture(Self.mp4())
        try await play(f, purpose: .pictureInPicture, at: 42_000)
        #expect(f.engines.made.map(\.kind) == [.native])
        #expect(f.pip.route == .engine)
        #expect(f.pip.isPossible)
        #expect(f.pip.buttonLabel == "Picture in Picture")

        try await f.pip.start()
        let system = try #require(f.systems.made.last)
        #expect(system.source.contentSource === f.engine.pictureInPicture?.contentSource)
        #expect(system.starts == 1)
        #expect(f.pip.isActive)
        #expect(f.engines.made.count == 1, "the same engine")
        #expect(f.engine.loads.count == 1, "nothing relaunched")
        #expect(f.provider.callCount("playbackInfo") == 1)

        // AVKit gives up after `start` returned: the player hears why.
        var failures: [FlickError] = []
        f.pip.onFailure = { failures.append($0) }
        system.onEvent?(.failed("The operation could not be completed"))
        #expect(!f.pip.isActive)
        #expect(failures.first?.message.contains("Picture in Picture could not start (The operation could not be completed).") == true)
        system.start()

        // The system's own controls stop it; then `stop()` has nothing to do.
        system.stop()
        #expect(!f.pip.isActive)
        f.pip.stop()
        #expect(system.stops == 1)
        #expect(system.starts == 2)
    }

    /// mpv plays and cannot do Picture in Picture (`MPVAbilities`): the
    /// title is relaunched on the system player at the same position and on
    /// the same delivery (`engine-native-pip`, D4), then PiP starts on the
    /// new engine's layer once it is possible.
    @Test func pipSwitchesToTheNativePlayerAtTheSamePosition() async throws {
        let f = fixture(Self.mp4())
        f.systems.possible = false
        try await play(f, at: 60_000)
        let mpv = f.engine
        #expect(mpv.kind == .mpv)
        #expect(f.pip.route == .nativeRelaunch)
        #expect(f.pip.isPossible)

        let started = Task { try await f.pip.start() }
        await until("relaunched") { f.engines.made.count == 2 && !f.systems.made.isEmpty }
        let native = f.engine
        #expect(native.kind == .native)
        let load = try #require(native.loads.first)
        #expect(load.startMs == 60_000)
        #expect(load.decision.engine == .native)
        #expect(load.decision.delivery == .direct, "never transcoded for PiP")
        #expect(load.decision.reasons.contains { $0.code == ReasonCode.engineNativePiP })
        let system = try #require(f.systems.made.last)
        #expect(system.source.contentSource === native.pictureInPicture?.contentSource)
        #expect(system.starts == 0, "not before the system says it is possible")
        // A second tap meanwhile: ignored, nothing relaunched again.
        #expect(f.pip.isStarting)
        try await f.pip.start()
        #expect(f.engines.made.count == 2)
        #expect(f.provider.callCount("stream") == 2)
        #expect(f.session.snapshot.error == nil)
        system.isPossible = true
        try await started.value
        #expect(system.starts == 1)
        #expect(!f.pip.isStarting)
        #expect(f.pip.isActive)
        #expect(f.pip.route == .engine)
    }

    /// Review minor 4: the route is worked out once per change of what it
    /// depends on, not on every position tick, and a view reading it is not
    /// invalidated by the position.
    @Test func theRouteIsNotDecidedAgainOnPositionTicks() async throws {
        let f = fixture(Self.mp4())
        try await play(f, at: 60_000)
        #expect(f.pip.route == .nativeRelaunch)
        let decisions = f.session.pictureInPictureDecisions
        #expect(decisions >= 1)
        let changed = Mutex(false)
        withObservationTracking { _ = f.pip.route } onChange: { changed.withLock { $0 = true } }
        for second in 61...80 { f.engine.emit(.position(ms: second * 1000)) }
        await until("ticks handled") { f.session.snapshot.positionMs == 80_000 }
        for _ in 0..<10 { _ = f.pip.route; _ = f.pip.isPossible; _ = f.pip.buttonLabel }
        #expect(f.session.pictureInPictureDecisions == decisions, "no decision per tick or per read")
        #expect(!changed.withLock { $0 }, "the button does not follow the position")
        #expect(f.pip.route == .nativeRelaunch)
        f.session.stop()
        #expect(f.pip.route == .unavailable)
        #expect(changed.withLock { $0 }, "a stop changes it")
    }

    /// D15: mpv plays a file the system player cannot open (MKV here, and
    /// *Always mpv* keeps mpv for anything): the button is disabled and says
    /// why; asking anyway relaunches nothing and never asks the server for a
    /// transcode.
    @Test func pipIsUnavailableForAnIneligibleFileWithoutTranscoding() async throws {
        let f = fixture(Self.mkv())
        try await play(f, at: 30_000)
        #expect(f.pip.route == .unavailable)
        #expect(!f.pip.isPossible)
        #expect(f.pip.buttonLabel == "Picture in Picture is not available for this file")
        await #expect(throws: FlickError.self) { try await f.pip.start() }
        #expect(f.engines.made.map(\.kind) == [.mpv])
        #expect(f.engine.loads.count == 1)
        #expect(f.provider.callCount("playbackInfo") == 1)
        #expect(f.provider.callCount("stream") == 1, "no server stream asked for")
        #expect(f.systems.made.isEmpty)
        #expect(!f.pip.isActive)

        // An eligible file with *Always mpv*: mpv stays, so no PiP either.
        let g = fixture(Self.mp4())
        var always = Settings()
        always.playback.playerEngine = .alwaysMPV
        try await play(g, settings: always, at: 30_000)
        #expect(g.pip.route == .unavailable)
        #expect(!g.pip.isPossible)

        // Nothing playing: nothing to put in Picture in Picture.
        let h = fixture(Self.mp4())
        #expect(h.pip.route == .unavailable)
    }

    // MARK: One session, two players (D8)

    /// Another window takes the session over: the displaced player's
    /// controller lets go (nothing bound to the other title's layer,
    /// nothing possible); only the owner's binds. Playing again, the
    /// displaced player follows the session again.
    @Test func aDisplacedPlayerLetsGoOfPictureInPicture() async throws {
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let url = URL(string: "https://srv/Videos/main/stream.mp4")!
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: Self.mp4(), policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: url, headers: [:], tokenizedURL: URL(string: "\(url.absoluteString)?api_key=x")!)
            $0.item = MediaItem(id: main, kind: .movie, title: "Film", originalLanguage: "en")
        }
        let engines = ScriptedEngines()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-pip-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend(), capabilities: CapabilityManager(probe: { report }), makeSession: { app in
            PlayerSession(engines: engines, capabilities: app.capabilities, catalog: app.catalog, audioSession: SilentAudioSession())
        })
        await app.catalog.add(provider)
        let systemsA = Systems(), systemsB = Systems()
        func controller(_ systems: Systems) -> PiPController {
            PiPController(session: app.player, supported: true) { source in
                let made = FakeSystemPiP(source, possible: true)
                systems.made.append(made)
                return made
            }
        }
        func playing(_ what: String, _ model: PlayerModel, load: Int) async {
            await until("\(what) loads") { engines.made.reduce(0) { $0 + $1.loads.count } == load }
            engines.made.last!.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 20_000))
            await until("\(what) plays") { model.phase == .playing }
        }

        ScreenAwake.silenceForTests()
        let a = PlayerModel(app: app, intent: PlayIntent(item: main, startMs: 0, lookForPrerolls: false), pip: controller(systemsA))
        a.start()
        await playing("A", a, load: 1)
        #expect(a.pip.route == .nativeRelaunch)

        ScreenAwake.silenceForTests()
        let b = PlayerModel(app: app, intent: PlayIntent(item: ItemRef(server: main.server, key: "other"), startMs: 0, lookForPrerolls: false), pip: controller(systemsB))
        b.start()
        await until("A displaced") { a.displaced }
        await playing("B", b, load: 2)
        #expect(!a.pip.following)
        #expect(a.pip.route == .unavailable && !a.pip.isPossible, "A no longer plays that title")
        #expect(b.pip.route == .nativeRelaunch)

        // B goes to the system player: only B's controller binds its layer.
        try await b.pip.start()
        #expect(engines.made.last?.kind == .native)
        #expect(systemsB.made.count == 1 && systemsB.made[0].starts == 1)
        #expect(systemsA.made.isEmpty, "nothing from A on B's layer")
        #expect(b.systemPiP)
        #expect(!a.systemPiP)

        // A plays again (displacing B): A follows again, B lets go.
        a.switchTo(main)
        await until("B displaced") { b.displaced }
        #expect(a.pip.following)
        #expect(!b.pip.following && !b.systemPiP)
        #expect(systemsB.made[0].stops == 1, "B's Picture in Picture stopped")
        await until("A loads") { engines.made.reduce(0) { $0 + $1.loads.count } == 4 }
        engines.made.last!.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 0))
        await until("A plays") { a.phase == .playing }
        #expect(a.pip.route != .unavailable)
        a.leave()
        b.leave()
    }

    // MARK: macOS mini player

    #if os(macOS)
    /// The desktop's `window_pip`: 24 % of the screen's width (256–640 pt),
    /// 16:9, 24 pt from the bottom-right corner of the visible area; back,
    /// the window takes its frame, level and full screen again.
    @Test func miniWindowRestoresFrameAndFullscreen() async throws {
        let screen = CGRect(x: 0, y: 40, width: 1512, height: 905)
        #expect(MiniPlayerWindow.frame(for: .mini, screen: screen) == CGRect(x: 1512 - 363 - 24, y: 40 + 24, width: 363, height: 204))
        #expect(MiniPlayerWindow.frame(for: .mini, screen: CGRect(x: 0, y: 0, width: 800, height: 600)).size == CGSize(width: 256, height: 144))
        #expect(MiniPlayerWindow.frame(for: .mini, screen: CGRect(x: -3000, y: 0, width: 3000, height: 1600)) == CGRect(x: -24 - 640, y: 24, width: 640, height: 360))
        let windowed = CGRect(x: 100, y: 120, width: 1200, height: 760)
        #expect(MiniPlayerWindow.frame(for: .restored(windowed), screen: screen) == windowed)
        // A frame left on a screen that is gone comes back onto this one, same size.
        let gone = MiniPlayerWindow.frame(for: .restored(CGRect(x: 4000, y: 120, width: 1200, height: 760)), screen: screen)
        #expect(gone.size == windowed.size && screen.contains(gone))
        // Two screens: the mini player was dragged to B; the window goes back
        // to its place on A, not centred on B.
        let screenB = CGRect(x: 1512, y: 0, width: 1920, height: 1055)
        #expect(MiniPlayerWindow.frame(for: .restored(windowed), screen: screenB, screens: [screen, screenB]) == windowed)
        #expect(MiniPlayerWindow.frame(for: .restored(windowed), screen: screenB, screens: [screenB]) != windowed, "A unplugged: centred on B")

        // A full-screen window: out of full screen first, then it shrinks.
        let window = FakeFullscreenWindow()
        window.full = true
        window.frame = CGRect(origin: .zero, size: CGSize(width: 1512, height: 982))
        window.screenFrame = screen
        let model = try playerModel()
        let fullscreen = WindowFullscreen()
        fullscreen.attach(window, model: model)
        #expect(model.fullscreen)
        let mini = MiniPlayerWindow(fullscreen: fullscreen)
        mini.attach(window, model: model)
        model.miniPlayer = true
        mini.apply(true)
        #expect(window.toggles == 1, "leaves full screen")
        #expect(window.frame.width == 1512, "not before full screen is left")
        window.full = false
        window.frame = windowed
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        await until("shrunk") { window.frame == MiniPlayerWindow.frame(for: .mini, screen: screen) }
        #expect(window.level == .floating)
        #expect(window.minSize == CGSize(width: 256, height: 144))
        #expect(!window.showsWindowButtons)
        #expect(!model.fullscreen)

        // Back to the full player: frame, level, size limit, buttons, full screen.
        model.miniPlayer = false
        mini.apply(false)
        #expect(window.frame == windowed)
        #expect(window.level == .normal)
        #expect(window.minSize == FakeFullscreenWindow.initialMinSize)
        #expect(window.showsWindowButtons)
        #expect(model.fullscreen)
        #expect(window.toggles == 2, "full screen again")

        // Two-screen restore through the window: dragged onto B, back on A.
        window.full = true
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        window.screenFrames = [screen, screenB]
        model.miniPlayer = true
        mini.apply(true)
        #expect(window.toggles == 3)
        window.full = false
        window.frame = windowed
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        await until("shrunk again") { window.frame == MiniPlayerWindow.frame(for: .mini, screen: screen) }
        window.screenFrame = screenB
        window.place(MiniPlayerWindow.frame(for: .mini, screen: screenB))
        model.miniPlayer = false
        mini.apply(false)
        #expect(window.frame == windowed, "back to its place on A")
        #expect(window.toggles == 4)
        window.full = true
        window.screenFrame = screen
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)

        // Back to the full player while full screen is still being left:
        // nothing shrinks, and full screen comes back once the exit ends.
        model.miniPlayer = true
        mini.apply(true)
        #expect(window.toggles == 5, "leaving full screen")
        model.miniPlayer = false
        mini.apply(false)
        window.full = false
        window.frame = windowed
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        await until("full screen again") { window.toggles == 6 }
        #expect(model.fullscreen)
        #expect(window.frame == windowed, "never shrank")
        #expect(window.level == .normal)

        // The player closes in the mini player: the frame comes back, and full
        // screen is left to `WindowFullscreen` (as when the player opened).
        let other = FakeFullscreenWindow()
        other.frame = windowed
        other.screenFrame = screen
        let second = try playerModel()
        let otherFullscreen = WindowFullscreen()
        otherFullscreen.attach(other, model: second)
        let otherMini = MiniPlayerWindow(fullscreen: otherFullscreen)
        otherMini.attach(other, model: second)
        second.miniPlayer = true
        otherMini.apply(true)
        #expect(other.frame == MiniPlayerWindow.frame(for: .mini, screen: screen))
        otherMini.restore()
        #expect(other.frame == windowed)
        #expect(other.level == .normal)
        #expect(other.toggles == 0)
    }
    #endif
}
