import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickPlayback
import FlickCapabilities
import FlickTestSupport
@testable import FlickPlayer
@testable import FlickUI

// Media keys, the lock screen and Control Center (task 21a): `NowPlaying`
// over a real `PlayerModel` and `PlayerSession` (scripted engine,
// `FakeProvider`), with the system's command center and info sink faked.
// The desktop's keys (`DESK/ui/src/nav/input.ts` KEYS): `MediaPlayPause` →
// play / pause, `MediaFastForward` / `MediaRewind` → ±10 s.

@MainActor @Suite struct NowPlayingTests {
    // MARK: Fixture

    /// The system's `MPRemoteCommandCenter` and `MPNowPlayingInfoCenter`:
    /// records what is offered and shown; the test presses the buttons.
    @MainActor final class FakeSystem: NowPlayingSystem {
        private(set) var handler: RemoteCommandHandler?
        private(set) var enabled: Set<RemoteCommandKind> = []
        private(set) var info: NowPlayingInfo?
        /// Every `setInfo`, clears included.
        private(set) var publishes = 0

        func setHandler(_ handler: RemoteCommandHandler?) { self.handler = handler }
        func setEnabled(_ commands: Set<RemoteCommandKind>) { enabled = commands }
        func setInfo(_ info: NowPlayingInfo?) {
            self.info = info
            publishes += 1
        }

        /// A press of a lock screen / Control Center button or a media key;
        /// `nil` when nothing handles it.
        func press(_ command: RemoteCommand) -> RemoteCommandStatus? { handler?(command) }
    }

    @MainActor private struct Fixture {
        let app: AppModel
        let model: PlayerModel
        let provider: FakeProvider
        let engines: ScriptedEngines
        let clock: ManualClock
        let system: FakeSystem
        let center: NowPlayingCenter
        let main: ItemRef
        var engine: ScriptedEngine { engines.made.last! }
    }

    private static func source() -> MediaSource {
        MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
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

    /// Episode 2 of season 1 of "Series", "Pilot"; `next` / `previous`: its neighbours.
    private func fixture(
        next: Bool = false,
        previous: Bool = false,
        intent build: (ItemRef) -> PlayIntent = { PlayIntent(item: $0, startMs: 0, lookForPrerolls: false) }
    ) throws -> Fixture {
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let episode = EpisodeInfo(seriesTitle: "Series", seasonNumber: 1, episodeNumber: 2)
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: Self.source(), policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/Videos/main/stream.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/Videos/main/stream.mkv?api_key=x")!)
            $0.item = MediaItem(id: main, kind: .episode, title: "Pilot", runtimeMs: 1_800_000, episode: episode)
            $0.adjacent = Adjacent(
                previous: previous ? MediaItem(id: ItemRef(server: main.server, key: "ep-1"), kind: .episode, title: "Before") : nil,
                next: next ? MediaItem(id: ItemRef(server: main.server, key: "ep-3"), kind: .episode, title: "After") : nil
            )
        }
        let engines = ScriptedEngines()
        let clock = ManualClock()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-nowplaying-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(
            paths: Paths(root: root), secrets: MemoryBackend(),
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: clock, catalog: app.catalog, audioSession: SilentAudioSession())
            }
        )
        let system = FakeSystem()
        let center = NowPlayingCenter(system: system)
        let model = PlayerModel(app: app, intent: build(main), clock: clock, nowPlaying: center)
        return Fixture(app: app, model: model, provider: provider, engines: engines, clock: clock, system: system, center: center, main: main)
    }

    private func started(_ f: Fixture) async {
        await f.app.catalog.add(f.provider)
        f.model.start()
    }

    private func until(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    private func settle() async {
        for _ in 0..<500 { await Task.yield() }
    }

    /// Waits for load number `load`, then has the title play at `position`.
    private func play(_ f: Fixture, load: Int = 1, at position: Int = 0) async {
        await until("load \(load)") { f.engines.made.last?.loads.count == load }
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: position))
        await until("playing") { f.model.phase == .playing && f.model.positionMs == position / 1000 * 1000 }
    }

    // MARK: Media keys

    /// Play / pause and ±10 s from the media keys, the lock screen and
    /// Control Center reach the title; the lock screen shows it as the
    /// player does ("Series", "S1 E2 · Pilot") with its duration, position
    /// and rate (0 once paused).
    @Test func mediaKeysPlayPauseAndSkipTenSeconds() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        // A load reports playing, then its start position: a jump the
        // system cannot extrapolate, published again.
        await until("title, playing, position") { f.system.info?.title == "Series" && f.system.info?.rate == 1 && f.system.info?.elapsedMs == 100_000 }
        #expect(NowPlaying.skipSeconds == 10, "the desktop's ±10 s (`MediaFastForward` / `MediaRewind`)")
        #expect(f.system.enabled == [.play, .pause, .togglePlayPause, .skipForward, .skipBackward, .changePlaybackPosition])
        let info = try #require(f.system.info)
        #expect(info.subtitle == "S1 E2 · Pilot")
        #expect(info.durationMs == 1_800_000)
        #expect(info.elapsedMs == 100_000)
        #expect(info.rate == 1)

        #expect(f.system.press(.togglePlayPause) == .success)
        #expect(f.engine.commands.last == .togglePause)
        #expect(f.system.press(.pause) == .success)
        #expect(f.engine.commands.last == .setPause(true))
        f.engine.emit(.paused(true))
        await until("paused") { f.model.phase == .paused }
        await until("rate 0") { f.system.info?.rate == 0 }
        #expect(f.system.info?.elapsedMs == 100_000)
        #expect(f.system.press(.play) == .success)
        #expect(f.engine.commands.last == .setPause(false))

        #expect(f.system.press(.skipForward(seconds: 10)) == .success)
        #expect(f.engine.commands.last == .seekRelative(ms: 10_000))
        #expect(f.model.positionMs == 110_000, "the timeline jumps at once")
        #expect(f.system.info?.elapsedMs == 110_000, "the lock screen too")
        #expect(f.system.press(.skipBackward(seconds: 10)) == .success)
        #expect(f.engine.commands.last == .seekRelative(ms: -10_000))
        #expect(f.system.info?.elapsedMs == 100_000)
        f.model.leave()
    }

    /// Scrubbing on the lock screen seeks there. Position reports do not
    /// republish (the system moves the position from elapsed + rate); a
    /// seek made in the player does.
    @Test func scrubbingFromTheLockScreenSeeks() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 30_000)
        await until("published") { f.system.info?.rate == 1 }

        #expect(f.system.press(.changePlaybackPosition(seconds: 600)) == .success)
        #expect(f.engine.commands.last == .seekAbsolute(ms: 600_000))
        #expect(f.model.positionMs == 600_000)
        #expect(f.system.info?.elapsedMs == 600_000)
        #expect(f.system.press(.changePlaybackPosition(seconds: -.infinity)) == .commandFailed)

        let publishes = f.system.publishes
        for step in 1...8 {
            f.clock.advance(by: .milliseconds(250))
            f.engine.emit(.position(ms: 600_000 + step * 250))
        }
        await until("position") { f.model.positionMs == 602_000 }
        await settle()
        #expect(f.system.publishes == publishes, "no publish per position tick")

        f.model.seek(to: 60_000)
        await until("in-app seek") { f.system.info?.elapsedMs == 60_000 }
        f.model.leave()
    }

    // MARK: Next / previous episode

    /// Next / previous track play the neighbouring episode, and are
    /// offered only when there is one.
    @Test func nextTrackPlaysTheNextEpisodeOnlyWhenThereIsOne() async throws {
        let f = try fixture(next: true)
        await started(f)
        await play(f, at: 100_000)
        await until("neighbours") { f.model.next != nil }
        await until("next offered") { f.system.enabled.contains(.nextTrack) }
        #expect(!f.system.enabled.contains(.previousTrack))
        #expect(f.system.press(.previousTrack) == .commandFailed)
        #expect(f.engine.loads.count == 1)
        #expect(f.system.press(.nextTrack) == .success)
        await until("next loads") { f.engine.loads.count == 2 }
        #expect(f.model.intent.item.key == "ep-3")
        f.model.leave()

        let g = try fixture()
        await started(g)
        await play(g, at: 100_000)
        await until("published") { g.system.info != nil }
        await settle()
        #expect(!g.system.enabled.contains(.nextTrack))
        #expect(g.system.press(.nextTrack) == .commandFailed)
        #expect(g.engine.loads.count == 1)
        g.model.leave()
    }

    /// A preroll: play / pause only, never a seek nor another episode.
    @Test func aPrerollOffersPlayPauseOnly() async throws {
        let f = try fixture(next: true) { main in
            PlayIntent(item: ItemRef(server: main.server, key: "clip"), startMs: 0, lookForPrerolls: false, preroll: PrerollChain(main: main, rest: []))
        }
        await started(f)
        await play(f, at: 1_000)
        await until("published") { f.system.info != nil }
        #expect(f.system.enabled == [.play, .pause, .togglePlayPause])
        let commands = f.engine.commands.count
        #expect(f.system.press(.skipForward(seconds: 10)) == .commandFailed)
        #expect(f.system.press(.changePlaybackPosition(seconds: 60)) == .commandFailed)
        #expect(f.system.press(.nextTrack) == .commandFailed)
        #expect(f.engine.commands.count == commands)
        #expect(f.system.press(.togglePlayPause) == .success)
        #expect(f.engine.commands.last == .togglePause)
        f.model.leave()
    }

    // MARK: One session, two windows (D8)

    /// Window B takes the session: B publishes and handles the commands; A,
    /// displaced, takes nothing away from B, closing or not.
    @Test func onlyTheOwnerPublishesNowPlaying() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        await until("A published") { f.system.info?.title == "Series" }
        #expect(f.center.holds(f.model.nowPlaying))

        let other = ItemRef(server: f.main.server, key: "other")
        f.provider.configure { $0.item = MediaItem(id: other, kind: .movie, title: "Film", runtimeMs: 1_800_000) }
        let b = PlayerModel(app: f.app, intent: PlayIntent(item: other, startMs: 0, lookForPrerolls: false), clock: f.clock, nowPlaying: f.center)
        b.start()
        await until("B loads") { f.engine.loads.count == 2 }
        await until("A displaced") { f.model.displaced }
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 5_000))
        await until("B playing") { b.phase == .playing && b.positionMs == 5_000 }
        await until("B published") { f.system.info?.title == "Film" }
        #expect(f.center.holds(b.nowPlaying))
        #expect(!f.center.holds(f.model.nowPlaying))
        #expect(!f.model.nowPlaying.following)
        #expect(f.model.nowPlaying.perform(.togglePlayPause) == .noActionableNowPlayingItem, "A acts on nothing")

        #expect(f.system.press(.skipForward(seconds: 10)) == .success)
        #expect(b.positionMs == 15_000, "the command went to B (\(b.positionMs))")

        f.model.leave()
        await settle()
        #expect(f.system.info?.title == "Film", "closing A leaves B's Now Playing")
        #expect(f.system.handler != nil)
        b.leave()
        #expect(f.system.info == nil)
        #expect(f.system.handler == nil)
    }

    /// Leaving the player takes the commands and the info away.
    @Test func closingThePlayerClearsNowPlaying() async throws {
        let f = try fixture(next: true)
        await started(f)
        await play(f, at: 100_000)
        await until("published") { f.system.info != nil && f.system.handler != nil }
        f.model.leave()
        #expect(f.system.info == nil)
        #expect(f.system.handler == nil)
        #expect(f.system.enabled.isEmpty)
        #expect(f.system.press(.togglePlayPause) == nil)
        #expect(!f.center.holds(f.model.nowPlaying))
        await settle()
        #expect(f.system.info == nil, "nothing published after closing")
    }
}
