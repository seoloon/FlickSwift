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

// Task 20: Play / Resume from a title's page, Home's carousel and the item
// menu (`Detail.tsx`, `Home.tsx`, `components/tv/ItemMenu.tsx`), under the
// *Resume* setting (D11), and the page reading the progress again once the
// player is left (P4).

@MainActor @Suite struct PlayResumeTests {
    // MARK: Fixture

    @MainActor private struct Fixture {
        let app: AppModel
        let router: Router
        let detail: DetailModel
        let provider: FakeProvider
        let engines: ScriptedEngines
        let main: ItemRef
        var engine: ScriptedEngine { engines.made.last! }
    }

    private static let runtimeMs = 1_800_000

    /// A movie on a `FakeProvider`, its page built as `DetailRoute` builds it
    /// (the app's overrides and commits), and a session over scripted engines.
    private func fixture(position: Int = 0, played: Bool = false) async throws -> Fixture {
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let source = MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: Self.runtimeMs,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/Videos/main/stream.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/Videos/main/stream.mkv?api_key=x")!)
            $0.item = Self.movie(main, position: position, played: played)
            $0.similar = []
        }
        let engines = ScriptedEngines()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-play-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(
            paths: Paths(root: root), secrets: MemoryBackend(),
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: ManualClock(), catalog: app.catalog, audioSession: SilentAudioSession())
            }
        )
        await app.catalog.add(provider)
        let detail = DetailModel(id: main, catalog: app.catalog, servers: { [provider.descriptor] },
                                 overlay: { app.overridden($0) }, commit: { app.commit($1, of: $0) })
        return Fixture(app: app, router: Router(), detail: detail, provider: provider, engines: engines, main: main)
    }

    private static func movie(_ id: ItemRef, position: Int = 0, played: Bool = false) -> MediaItem {
        MediaItem(id: id, kind: .movie, title: "Arrival", runtimeMs: runtimeMs, user: UserState(played: played, positionMs: position))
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

    private func until(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    /// Presses `button` as the page does, then opens the player the router
    /// now shows, as `PlayerScreen` does.
    private func press(_ button: DetailView.PlayButton, _ f: Fixture) -> PlayerModel? {
        DetailView.press(button, router: f.router)
        guard let intent = f.router.player else { return nil }
        ScreenAwake.silenceForTests()
        let model = PlayerModel(app: f.app, intent: intent, clock: ManualClock())
        model.onClose = { [router = f.router] in if router.player == intent { router.closePlayer() } }
        model.start()
        return model
    }

    // MARK: The page's buttons

    @Test func resumeButtonStartsAtTheResumePoint() async throws {
        let f = try await fixture(position: 1_200_000)
        await f.detail.load()
        let item = try #require(f.detail.item)
        let buttons = DetailView.playButtons(item: item, resume: f.app.settings.playback.resume)
        let resume = try #require(buttons.first)
        #expect(resume.role == .resume)
        #expect(resume.label == "Resume · 10 min left", "the desktop's label, with the time left")
        #expect(resume.intent == PlayIntent(item: f.main, startMs: 1_200_000, lookForPrerolls: true))

        let player = press(resume, f)
        #expect(f.router.player?.startMs == 1_200_000)
        await until("load") { f.engines.made.last?.loads.count == 1 }
        #expect(f.engine.loads.first?.startMs == 1_200_000, "the engine opens the title at the resume point")
        player?.leave()
    }

    @Test func startOverStartsAtZero() async throws {
        let f = try await fixture(position: 1_200_000)
        await f.detail.load()
        let item = try #require(f.detail.item)
        let buttons = DetailView.playButtons(item: item, resume: .ask)
        #expect(buttons.map(\.role) == [.resume, .startOver])
        let startOver = try #require(buttons.last)
        #expect(startOver.label == "Start Over")
        #expect(startOver.intent == PlayIntent(item: f.main, startMs: 0, lookForPrerolls: true))

        let player = press(startOver, f)
        #expect(f.router.player?.startMs == 0)
        await until("load") { f.engines.made.last?.loads.count == 1 }
        let load = try #require(f.engine.loads.first)
        #expect(load.startMs == 0, "from the start")
        player?.leave()
    }

    /// D11: *Ask* = Resume + Start Over, *Always resume* = Resume only,
    /// *Always start over* = Play from 0 (Resume stays in the item menu).
    @Test func resumeSettingStartOverShowsOnlyPlay() {
        let id = ItemRef(server: ServerID(), key: "1")
        let started = Self.movie(id, position: 1_200_000)
        func roles(_ item: MediaItem, _ resume: ResumeBehavior) -> [DetailView.PlayButton.Role] {
            DetailView.playButtons(item: item, resume: resume).map(\.role)
        }

        let startOver = DetailView.playButtons(item: started, resume: .startOver)
        #expect(startOver.map(\.role) == [.play])
        #expect(startOver.first?.label == "Play")
        #expect(startOver.first?.intent == PlayIntent(item: id, startMs: 0, lookForPrerolls: true), "Play from 0")
        #expect(ItemMenu.entries(for: started).map(\.id).prefix(2) == ["play", "restart"], "Resume stays in the item menu")
        #expect(ItemMenu.entries(for: started).first?.label == "Resume · 10 min left")

        #expect(roles(started, .ask) == [.resume, .startOver])
        #expect(roles(started, .resume) == [.resume])
        #expect(DetailView.playButtons(item: started, resume: .resume).first?.intent.startMs == 1_200_000)

        // Not started, or watched (the resume point is cleared): Play, whatever the setting.
        for item in [Self.movie(id), Self.movie(id, played: true)] {
            for resume in ResumeBehavior.allCases {
                #expect(roles(item, resume) == [.play], "\(resume)")
                #expect(DetailView.playButtons(item: item, resume: resume).first?.intent.startMs == 0)
            }
        }
        // Under a minute left: no time in the label.
        #expect(DetailView.playButtons(item: Self.movie(id, position: Self.runtimeMs - 30_000), resume: .ask).first?.label == "Resume")
        // A series or a season opens its page instead.
        #expect(DetailView.playButtons(item: MediaItem(id: id, kind: .series, title: "Show"), resume: .ask).isEmpty)
    }

    // MARK: Item menu

    @Test func itemMenuOffersPlayResumeAndStartOverLikeTheDesktop() {
        let id = ItemRef(server: ServerID(), key: "1")
        let fresh = ItemMenu.entries(for: Self.movie(id))
        #expect(fresh.map(\.id) == ["play", "open", "played", "favorite"])
        #expect(fresh.map(\.label).prefix(2) == ["Play", "Details"])
        #expect(ItemMenu.intent(for: "play", of: Self.movie(id)) == PlayIntent(item: id, startMs: 0, lookForPrerolls: true))

        let started = Self.movie(id, position: 1_200_000)
        #expect(ItemMenu.entries(for: started).map(\.label).prefix(3) == ["Resume · 10 min left", "Start over", "Details"])
        #expect(ItemMenu.intent(for: "play", of: started)?.startMs == 1_200_000)
        #expect(ItemMenu.intent(for: "restart", of: started)?.startMs == 0)
        #expect(ItemMenu.intent(for: "open", of: started) == nil)

        let series = ItemMenu.entries(for: MediaItem(id: id, kind: .series, title: "Show"))
        #expect(series.map(\.id) == ["open", "played", "favorite"])
        #expect(series.first?.label == "Open")
    }

    // MARK: Leaving the player (P4)

    /// The page under the player reads the title again once it is left, and
    /// shows the progress made: the server's copy is forgotten once the Stop
    /// report is answered, and the page's task id follows `homeGeneration`.
    @Test func closingThePlayerRefreshesProgress() async throws {
        let f = try await fixture()
        await f.detail.load()
        let fresh = try #require(f.detail.item)
        #expect(DetailView.playButtons(item: fresh, resume: .ask).map(\.role) == [.play])
        let before = DetailView.Reload(attempt: 0, generation: f.app.homeGeneration)

        let play = try #require(DetailView.playButtons(item: fresh, resume: .ask).first)
        let player = try #require(press(play, f))
        await until("load") { f.engines.made.last?.loads.count == 1 }
        f.engine.emit(.fileLoaded, .duration(ms: Self.runtimeMs), .playbackRestart, .position(ms: 600_000))
        await until("playing") { player.phase == .playing && player.positionMs == 600_000 }
        // What the server keeps from the progress reports.
        f.provider.configure { $0.item = Self.movie(f.main, position: 600_000) }
        #expect(await f.app.catalog.cachedItem(f.main) != nil, "the page's copy is cached")

        player.leave()
        #expect(f.router.player == nil, "the page shows again")
        let after = DetailView.Reload(attempt: 0, generation: f.app.homeGeneration)
        #expect(before != after, "the page's task runs again")
        #expect(f.app.homeKey.generation == 1, "Home reads again too")

        // The catalogue forgets its copy once the Stop report is answered.
        var forgotten = false
        for _ in 0..<2_000 where !forgotten {
            forgotten = await f.app.catalog.cachedItem(f.main) == nil
            await Task.yield()
        }
        #expect(forgotten, "catalog.invalidateItem after the Stop report")
        #expect(f.provider.reports.last?.kind == .stop)

        let reads = f.provider.callCount("item")
        await f.detail.load()
        #expect(f.provider.callCount("item") == reads + 1, "the server's copy, not the cached one")
        let reloaded = try #require(f.detail.item)
        #expect(reloaded.user.positionMs == 600_000)
        let buttons = DetailView.playButtons(item: reloaded, resume: .ask)
        #expect(buttons.map(\.role) == [.resume, .startOver])
        #expect(buttons.first?.label == "Resume · 20 min left")
        #expect(buttons.first?.intent.startMs == 600_000)
    }
}
