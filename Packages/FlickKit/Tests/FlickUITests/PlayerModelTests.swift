import Testing
import Foundation
import QuartzCore
import SwiftUI
import AVKit
import FlickCore
import FlickCatalog
import FlickStorage
import FlickPlayback
import FlickCapabilities
import FlickTestSupport
#if os(macOS)
import AppKit
#endif
@testable import FlickPlayer
@testable import FlickUI

typealias Settings = FlickCore.Settings

// `PlayerModel`: the flow of `DESK/ui/src/features/player/PlayerView.tsx`
// (chrome timer, markers, Up Next and its countdown, prerolls, `ended`)
// over a real `PlayerSession` driven by a scripted engine and `FakeProvider`.
// Every timer runs on the `ManualClock`.

@MainActor @Suite struct PlayerModelTests {
    #if os(macOS)
    // MARK: Typing over the player (the room chat)

    private struct Composer: View {
        let model: PlayerModel
        let spatial: SpatialFocus
        let typed: (String) -> Void
        @State private var text = ""
        @State private var keys = true
        @FocusState private var focus: PlayerFocus?

        var body: some View {
            FlickTextField("Message", text: $text, autofocus: true)
                .onChange(of: text) { typed(text) }
                .modifier(PlayerKeys(model: model, focus: $focus, keys: $keys))
                .environment(\.spatialFocus, spatial)
                .environment(Router())
        }
    }

    @Test func spaceTypedInATextFieldIsTheFieldsNotPlayPause() async throws {
        let f = try fixture()
        await started(f)
        await until("playing") { !f.engines.made.isEmpty }
        let spatial = SpatialFocus()
        var typed = ""
        let app = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Composer(model: f.model, spatial: spatial) { typed = $0 })
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        await until("field focused") { spatial.typing }
        for (characters, code) in [("a", UInt16(0)), (" ", 49), ("b", 11)] {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                app.sendEvent(try #require(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
            }
        }
        await until("typed") { typed.hasSuffix("b") }
        #expect(typed == "a b")
        #expect(!f.engine.commands.contains(.togglePause))
    }
    #endif

    // MARK: Fixture

    @MainActor private struct Fixture {
        let app: AppModel
        let model: PlayerModel
        let provider: FakeProvider
        let engines: ScriptedEngines
        let clock: ManualClock
        let main: ItemRef
        var engine: ScriptedEngine { engines.made.last! }

        func ref(_ key: String) -> ItemRef { ItemRef(server: main.server, key: key) }
    }

    private static let next = "ep-2"

    private func fixture(
        kind: ItemKind = .movie,
        intent build: (ItemRef) -> PlayIntent = { PlayIntent(item: $0, startMs: 0, lookForPrerolls: false) },
        withNext: Bool = false,
        markers: [Marker]? = nil,
        prerolls: [String] = [],
        settings change: (inout Settings) -> Void = { _ in },
        airPlay: ((AppModel) -> AirPlayCoordinator)? = nil
    ) throws -> Fixture {
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let source = MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
        let nextItem = MediaItem(id: ItemRef(server: main.server, key: Self.next), kind: .episode, title: "Next one")
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/Videos/main/stream.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/Videos/main/stream.mkv?api_key=x")!)
            $0.item = MediaItem(id: main, kind: kind, title: "Title", runtimeMs: 1_800_000)
            $0.markers = markers
            $0.adjacent = withNext ? Adjacent(next: nextItem) : nil
            $0.prerolls = prerolls.map { ItemRef(server: main.server, key: $0) }
        }
        let engines = ScriptedEngines()
        let clock = ManualClock()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-player-\(UUID().uuidString)")
        let report = Self.report()
        let app = try AppModel(
            paths: Paths(root: root), secrets: MemoryBackend(),
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: clock, catalog: app.catalog, audioSession: SilentAudioSession())
            }
        )
        change(&app.settings)
        ScreenAwake.silenceForTests()
        let model = PlayerModel(app: app, intent: build(main), clock: clock, airPlay: airPlay?(app))
        return Fixture(app: app, model: model, provider: provider, engines: engines, clock: clock, main: main)
    }

    private func started(_ f: Fixture) async {
        await f.app.catalog.add(f.provider)
        f.model.start()
    }

    static func report() -> CapabilityReport {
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

    /// Lets the session, its engine stream and the model's observation run.
    private func until(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    /// Yields for a while, for checks that something does *not* happen.
    private func settle() async {
        for _ in 0..<500 { await Task.yield() }
    }

    /// Waits for load number `load`, then makes the title start playing at `position`.
    private func play(_ f: Fixture, load: Int = 1, at position: Int = 0, duration: Int = 1_800_000) async {
        await until("load \(load)") { f.engines.made.last?.loads.count == load }
        f.engine.emit(.fileLoaded, .duration(ms: duration), .playbackRestart, .position(ms: position))
        await until("playing") { f.model.phase == .playing && f.model.positionMs == position / 1000 * 1000 }
    }

    // MARK: Flick Frame (`PlayerView.tsx`)

    /// Flick Frame is on, its window moves recorded instead of made.
    private func inFrame(_ f: Fixture) async -> FrameMoves {
        let moves = FrameMoves()
        f.app.frameWindow = FrameWindow(setFullscreen: { moves.asked.append($0) }, sized: {})
        f.app.setFrame(true)
        return moves
    }

    /// Flick Frame is already full screen: the button reads Exit Flick Frame
    /// and leaves the Frame, window included; Back leaves the player.
    @Test func fullscreenButtonLeavesFlickFrame() async throws {
        let f = try fixture()
        await started(f)
        await play(f)
        let moves = await inFrame(f)
        f.model.fullscreen = true
        #expect(f.model.inFrame)
        f.model.toggleFullscreen()
        await until("Frame left") { !f.app.frame }
        #expect(moves.asked == [true, false], "the window leaves full screen")
        #expect(f.model.fullscreen, "until the window's exit says so (`WindowFullscreen.follow`)")

        f.app.setFrame(true)
        #expect(f.model.handle(.back, onTimeline: false) == .handled)
        #expect(f.model.closed, "Back leaves the player, not full screen")
    }

    /// `setPipMode`: the mini player leaves Flick Frame without moving the
    /// window (the mini player does), and brings it back after, whether it
    /// goes back to the full player or the player closes.
    @Test func miniPlayerLeavesAndRestoresFlickFrame() async throws {
        let f = try fixture()
        await started(f)
        await play(f)
        let moves = await inFrame(f)
        f.model.miniPlayer = true
        await until("Frame gives way") { !f.app.frame }
        f.model.exitMiniPlayer()
        await until("Frame back") { f.app.frame }

        f.model.miniPlayer = true
        await until("Frame gives way again") { !f.app.frame }
        f.model.leave()
        await until("Frame back on close") { f.app.frame }
        #expect(moves.asked == [true], "only entering the Frame moved the window")

        // Outside Flick Frame the mini player leaves it off.
        let g = try fixture()
        await started(g)
        g.model.miniPlayer = true
        g.model.exitMiniPlayer()
        await settle()
        #expect(!g.app.frame)
    }

    #if os(macOS)
    /// *Fullscreen on play* is skipped in Flick Frame: it is already full screen.
    @Test func fullscreenOnPlayIsSkippedInFrame() async throws {
        let f = try fixture(settings: { $0.playback.fullscreenOnPlay = true })
        _ = await inFrame(f)
        await started(f)
        #expect(!f.model.fullscreen)
    }
    #endif

    // MARK: AirPlay (task 18)

    /// Review C1: the receiver fails (the session shows its error on
    /// AirPlay): the coordinator brings the title back here at once, with a
    /// FLK-CAST-005 toast, and "Playback stopped" never shows over it.
    @Test func anAirPlayReceiverFailureNeverShowsPlaybackStopped() async throws {
        let routes = SimulatedRoutes()
        routes.route = AirPlayRoute(name: "Living Room")
        let f = try fixture(airPlay: { app in
            AirPlayCoordinator(session: app.player, routes: routes, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        })
        await started(f)
        await play(f, at: 40_000)
        #expect(f.engine.kind == .native)
        #expect(f.app.player.current?.purpose == .airPlay)

        f.engine.emit(.endFileError("receiver gone"))
        await until("back here") { f.engines.made.count == 2 }
        await settle()
        #expect(f.engine.kind == .mpv)
        #expect(f.engine.loads.first?.startMs == 40_000)
        #expect(f.model.error == nil)
        #expect(f.model.phase == .loading)
        #expect(f.app.toast?.message.contains("(FLK-CAST-005)") == true)
        await play(f, at: 40_000)
        #expect(f.model.error == nil)
        #expect(f.model.phase == .playing)
    }

    // MARK: Chrome

    @Test func chromeHidesAfter3500msOnlyWhilePlayingAndNoPanelIsOpen() async throws {
        let f = try fixture()
        await started(f)
        await play(f)
        #expect(f.model.chrome)
        await until("hide timer") { f.clock.pending == 1 }
        f.clock.advance(by: .milliseconds(3499))
        await settle()
        #expect(f.model.chrome, "not before 3.5 s")
        f.clock.advance(by: .milliseconds(1))
        await until("hidden") { !f.model.chrome }
        #expect(!f.model.chromeVisible)

        // An open panel keeps it up.
        f.model.poke()
        #expect(f.model.chrome)
        f.model.menuOpen = true
        await until("hide timer") { f.clock.pending == 1 }
        f.clock.advance(by: PlaybackFlow.hideAfter)
        await settle()
        #expect(f.model.chrome, "the menu is open")
        f.model.menuOpen = false
        await until("hide timer") { f.clock.pending == 1 }
        f.model.episodesOpen = true
        f.clock.advance(by: PlaybackFlow.hideAfter)
        await settle()
        #expect(f.model.chrome, "the episodes panel is open")
        f.model.episodesOpen = false
        await until("hide timer") { f.clock.pending == 1 }
        f.clock.advance(by: PlaybackFlow.hideAfter)
        await until("hidden") { !f.model.chrome }

        // Paused keeps it up.
        f.engine.emit(.paused(true))
        await until("paused") { f.model.phase == .paused }
        #expect(f.model.chrome)
        f.clock.advance(by: .seconds(10))
        await settle()
        #expect(f.model.chrome && f.model.chromeVisible)
    }

    // MARK: Markers

    #if !os(tvOS)
    @Test func theTrackButtonsOpenTheirPageAndCloseIt() throws {
        let f = try fixture()
        f.model.toggleTracks(.audio)
        #expect(f.model.menuOpen && f.model.menuPage == .audio)
        f.model.toggleTracks(.subtitles)
        #expect(f.model.menuOpen && f.model.menuPage == .subtitles)
        f.model.toggleTracks(.subtitles)
        #expect(!f.model.menuOpen)
    }
    #endif

    @Test func autoSkipSeeksToTheMarkerEnd() async throws {
        let intro = Marker(kind: .intro, startMs: 10_000, endMs: 40_000)
        let f = try fixture(markers: [intro]) { $0.playback.skipIntro = .auto }
        await started(f)
        await play(f, at: 1_000)
        await until("markers") { f.model.markers == [intro] }
        f.engine.emit(.position(ms: 12_000))
        await until("seek") { f.engine.commands.contains(.seekAbsolute(ms: 40_000)) }
        #expect(f.model.positionMs == 40_000, "the timeline jumps at once")
        #expect(!f.model.showsSkip, "no button in automatic mode")
        f.engine.emit(.position(ms: 40_250))
        await settle()
        #expect(f.engine.commands.filter { $0 == .seekAbsolute(ms: 40_000) }.count == 1)

        // Button mode: a button, no seek; it stays up 12 s, then comes back with the chrome.
        let b = try fixture(markers: [intro]) { $0.playback.skipIntro = .button }
        await started(b)
        await play(b, at: 1_000)
        await until("markers") { b.model.markers == [intro] }
        b.engine.emit(.position(ms: 12_000))
        await until("skip button") { b.model.showsSkip }
        #expect(PlaybackFlow.skipLabel(.intro) == "Skip Intro")
        #expect(b.model.skipButtonVisible)
        #expect(!b.engine.commands.contains(.seekAbsolute(ms: 40_000)))
        // Up from the timeline goes to the button above it, not to the menu.
        #expect(b.model.handle(.move(.up), onTimeline: true) == .ignored)
        #expect(!b.model.menuOpen)
        await until("timers") { b.clock.pending == 2 }
        b.clock.advance(by: .seconds(12))
        await until("expired") { b.model.skipExpired }
        #expect(!b.model.skipButtonVisible, "the chrome hid at 3.5 s, the button at 12 s")
        b.model.poke()
        #expect(b.model.skipButtonVisible, "back with the controls")
        b.model.seek(to: intro.endMs)
        #expect(!b.model.showsSkip)
        #expect(b.engine.commands.contains(.seekAbsolute(ms: 40_000)))
    }

    // MARK: Up Next

    @Test func countdownStartsOnceThenPlaysTheNextEpisode() async throws {
        let f = try fixture(kind: .episode, withNext: true) {
            $0.playback.autoplayNext = true
            $0.playback.autoplayCountdownSecs = 5
        }
        await started(f)
        await play(f, at: 600_000)
        await until("adjacent") { f.model.next != nil }
        // Let the chrome timer go, so the countdown is the only sleeper.
        await until("hide timer") { f.clock.pending == 1 }
        f.clock.advance(by: PlaybackFlow.hideAfter)
        await until("hidden") { !f.model.chrome }
        #expect(f.model.countdown == nil)

        f.engine.emit(.position(ms: 1_775_000))
        await until("countdown") { f.model.countdown == 5 && f.clock.pending == 1 }
        #expect(f.model.nextUpVisible)
        f.engine.emit(.position(ms: 1_776_000))
        await until("position") { f.model.positionMs == 1_776_000 }
        #expect(f.model.countdown == 5, "started once, not again on every position")
        for left in [4, 3, 2, 1] {
            f.clock.advance(by: .seconds(1))
            await until("countdown \(left)") { f.model.countdown == left && f.clock.pending == 1 }
        }
        #expect(f.model.intent.item == f.main)
        f.clock.advance(by: .seconds(1))
        await until("next episode") { f.model.intent.item == f.ref(Self.next) }
        #expect(f.model.countdown == nil)
        #expect(f.model.intent.lookForPrerolls == false)
        let left = MediaItem(id: f.main, kind: .episode, title: "Title", user: UserState(positionMs: 600_000))
        #expect(f.app.homeGeneration == 1)
        #expect(f.app.overridden(left).user.played == true, "left during the credits: watched (R-T13-1)")
        #expect(f.app.overridden(left).user.positionMs == 0)
        await play(f, load: 2)
        #expect(f.engine.loads.last?.startMs == 0)
    }

    @Test func viewCreditsDismissesUpNextAndItsCountdown() async throws {
        let f = try fixture(kind: .episode, withNext: true)
        await started(f)
        await play(f, at: 1_775_000)
        await until("countdown") { f.model.countdown != nil }
        f.model.dismissNextUp()
        #expect(f.model.countdown == nil)
        #expect(f.model.nextDismissed)
        #expect(!f.model.nextUpVisible)
        f.clock.advance(by: .seconds(30))
        await settle()
        #expect(f.model.intent.item == f.main, "the countdown is gone with the card")
    }

    // MARK: End of a title

    @Test func endedAdvancesPrerollsThenTheTitle() async throws {
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 0, lookForPrerolls: true) }, markers: [], prerolls: ["pre-1", "pre-2"])
        await started(f)
        await until("first preroll") { f.model.intent.item == f.ref("pre-1") }
        #expect(f.model.intent.preroll == PrerollChain(main: f.main, rest: [f.ref("pre-2")]))
        await play(f, load: 1, duration: 30_000)
        #expect(f.model.prerollSkipVisible)
        f.engine.emit(.endReached)
        await until("second preroll") { f.model.intent.item == f.ref("pre-2") }
        #expect(f.model.intent.preroll == PrerollChain(main: f.main, rest: []))
        await play(f, load: 2, duration: 30_000)
        f.engine.emit(.endReached)
        await until("the title") { f.model.intent.item == f.main }
        #expect(f.model.intent.preroll == nil)
        #expect(f.model.intent.lookForPrerolls == false, "prerolls are looked for once")
        await play(f, load: 3)
        await until("start report") { !f.provider.reports.isEmpty }
        #expect(f.provider.reports.allSatisfy { $0.item == f.main }, "prerolls are never reported")
        await until("markers") { f.provider.callCount("markers") == 2 }
        #expect(f.provider.callCount("adjacent") == 2, "the title's markers and episodes (at the start, then again for the title), never the prerolls'")
        #expect(f.app.homeGeneration == 0, "a preroll changes nothing on the server")
    }

    @Test func prerollSkipGoesToTheNextClip() async throws {
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 0, lookForPrerolls: true) }, prerolls: ["pre-1"])
        await started(f)
        await until("preroll") { f.model.intent.item == f.ref("pre-1") }
        await play(f, load: 1, duration: 30_000)
        f.model.advancePreroll()
        await until("the title") { f.model.intent.item == f.main && f.model.intent.preroll == nil }
    }

    @Test func prerollLookupGivesUpAfterThreeSeconds() async throws {
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 0, lookForPrerolls: true) }, prerolls: ["pre-1"])
        f.provider.delay = .seconds(60)
        await started(f)
        await until("lookup") { f.provider.callCount("prerolls") == 1 }
        f.provider.delay = .zero
        await until("timers") { f.clock.pending == 2 }
        f.clock.advance(by: .milliseconds(2999))
        await settle()
        #expect(f.provider.callCount("playbackInfo") == 0, "still waiting for the server")
        f.clock.advance(by: .milliseconds(1))
        await until("the title") { f.provider.callCount("playbackInfo") == 1 }
        #expect(f.model.intent.item == f.main)
        #expect(f.model.intent.preroll == nil)
        await play(f)
    }

    @Test func prerollsAreOnlyLookedForAtAFreshStart() async throws {
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 120_000, lookForPrerolls: true) }, prerolls: ["pre-1"])
        await started(f)
        await play(f, at: 120_000)
        #expect(f.provider.callCount("prerolls") == 0, "resuming skips the prerolls")
        #expect(f.engine.loads.first?.startMs == 120_000)
    }

    @Test func aFailingPrerollNeverBlocksTheTitle() async throws {
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 0, lookForPrerolls: true) }, prerolls: ["pre-1"])
        f.engines.loadFailures = 1
        await started(f)
        await until("the title") { f.model.intent.item == f.main && f.engines.made.last?.loads.count == 1 }
        #expect(f.model.intent.preroll == nil)
        await play(f)
        #expect(f.model.error == nil, "the preroll's failure is not shown")
    }

    @Test func endedLeavesWhenNoNextOrAutoplayOff() async throws {
        // A movie: nothing follows.
        let movie = try fixture()
        var closes = 0
        movie.model.onClose = { closes += 1 }
        await started(movie)
        await play(movie, at: 1_700_000)
        movie.engine.emit(.endReached)
        await until("closed") { movie.model.closed }
        #expect(closes == 1)
        #expect(movie.app.player.snapshot.phase == .idle, "the session is stopped")

        // An episode with a next one, autoplay off.
        let episode = try fixture(kind: .episode, withNext: true) { $0.playback.autoplayNext = false }
        await started(episode)
        await play(episode, at: 1_700_000)
        await until("adjacent") { episode.model.next != nil }
        episode.engine.emit(.endReached)
        await until("closed") { episode.model.closed }
        #expect(episode.model.intent.item == episode.main)
        #expect(episode.engines.made.last?.loads.count == 1, "the next episode was not started")
    }

    @Test func endedPlaysTheNextEpisodeWithAutoplay() async throws {
        let f = try fixture(kind: .episode, withNext: true)
        await started(f)
        await play(f, at: 1_700_000)
        await until("adjacent") { f.model.next != nil }
        f.engine.emit(.endReached)
        await until("next episode") { f.model.intent.item == f.ref(Self.next) }
        #expect(!f.model.closed)
    }

    // MARK: Home and the server (P4)

    @Test func leavingCommitsTheProgressSoHomeReloads() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 600_000)
        let item = MediaItem(id: f.main, kind: .movie, title: "Title")
        f.model.leave()
        #expect(f.model.closed)
        #expect(f.app.homeGeneration == 1)
        #expect(f.app.overridden(item).user.positionMs == 600_000)
        #expect(f.app.overridden(item).user.played == false)
        f.model.leave()
        #expect(f.app.homeGeneration == 1, "once")

        let ended = try fixture()
        await started(ended)
        await play(ended, at: 1_790_000)
        ended.engine.emit(.endReached)
        await until("closed") { ended.model.closed }
        let watched = MediaItem(id: ended.main, kind: .movie, title: "Title", user: UserState(positionMs: 1_790_000))
        #expect(ended.app.homeGeneration == 1)
        #expect(ended.app.overridden(watched).user.played == true)
        #expect(ended.app.overridden(watched).user.positionMs == 0)
    }

    /// Back during the credits (or the last 30 s), next episode or not, is watched.
    @Test func leavingDuringTheCreditsCountsAsWatched() async throws {
        func left(at position: Int, markers: [Marker]? = nil) async throws -> UserState {
            let f = try fixture(markers: markers)
            await started(f)
            if markers != nil { await until("markers") { f.model.markers == markers } }
            await play(f, at: position)
            f.model.leave()
            #expect(f.app.homeGeneration == 1)
            return f.app.overridden(MediaItem(id: f.main, kind: .movie, title: "Title", user: UserState(positionMs: 1))).user
        }
        let lastSeconds = try await left(at: 1_771_000)
        #expect(lastSeconds.played == true && lastSeconds.positionMs == 0, "30 s before the end, no next episode")
        let credits = try await left(at: 1_701_000, markers: [Marker(kind: .credits, startMs: 1_700_000, endMs: 1_800_000)])
        #expect(credits.played == true && credits.positionMs == 0, "the credits marker")
        let before = try await left(at: 1_699_000, markers: [Marker(kind: .credits, startMs: 1_700_000, endMs: 1_800_000)])
        #expect(before.played == false && before.positionMs == 1_699_000, "before the credits: the resume point")
    }

    // MARK: After the Stop report (R-T13-1, review I2)

    /// Leaving masks the server with this playback's point at once (no card
    /// flashes the old one), until the server answers the Stop report. Then
    /// Home and the title's page read again (its cached detail is already
    /// forgotten), and fresh data wins: progress made later on another
    /// device shows. Data read before this playback (a grid loaded earlier)
    /// still shows this playback's point.
    @Test func theServerWinsOnceTheStopReportIsAnswered() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 600_000)
        await until("detail cached") { f.model.item != nil }
        let key = f.app.homeKey
        f.provider.delay = .milliseconds(150)
        f.model.leave()
        #expect(f.app.homeGeneration == 1, "Home reads at once")
        func shown(_ position: Int, playedAt: Date?, readAt: Date? = Date()) -> Int {
            var item = MediaItem(id: f.main, kind: .movie, title: "Title", user: UserState(positionMs: position, lastPlayed: playedAt))
            item.readAt = readAt
            return f.app.overridden(item).user.positionMs
        }
        #expect(shown(900_000, playedAt: Date()) == 600_000, "until the server answers, this playback's point shows")

        await f.app.player.idle()
        await until("read again after the report") { f.app.homeGeneration == 2 }
        #expect(f.app.homeKey != key)
        #expect(await f.app.catalog.cachedItem(f.main) == nil, "the title's page reads it from the server")
        #expect(shown(900_000, playedAt: Date()) == 900_000, "a fresh server value wins")
        #expect(shown(100_000, playedAt: .distantPast) == 600_000, "data read before this playback still shows it")
        #expect(shown(100_000, playedAt: nil) == 600_000)
    }

    /// A toggle after a playback is the person's (chantier 1): the report
    /// landing later never takes it back.
    @Test func aToggleAfterAPlaybackOutlivesItsReport() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 600_000)
        f.provider.delay = .milliseconds(150)
        f.model.leave()
        let listed = MediaItem(id: f.main, kind: .movie, title: "Title", user: UserState(positionMs: 600_000))
        await f.app.toggle(.played, of: listed)
        await f.app.player.idle()
        await until("read again after the report") { f.app.homeGeneration == 3 }
        var copy = MediaItem(id: f.main, kind: .movie, title: "Title", user: UserState(played: false, positionMs: 900_000, lastPlayed: Date()))
        copy.readAt = Date()
        let fresh = f.app.overridden(copy)
        #expect(fresh.user.played == true, "the toggle stays")
        #expect(fresh.user.positionMs == 0, "and its cleared resume point")
    }

    // MARK: Quitting (review minor 1)

    /// Quitting stops the title and sends its Stop report (the desktop's
    /// `shutdown` on window `Destroyed`), then waits for the answer.
    @Test func quittingSendsTheStopReport() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        await f.app.prepareToQuit()
        let stop = try #require(f.provider.reports.last)
        #expect(stop.kind == .stop)
        #expect(stop.positionMs == 300_000)
        #expect(f.app.player.engine == nil, "the engine is released")
        #expect(f.app.player.snapshot.phase == .idle)
    }

    /// A server that never answers does not hold quitting: the wait is bounded.
    @Test func quittingWaitsForTheReportOnlySoLong() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        f.provider.delay = .seconds(3600)
        let started = ContinuousClock.now
        await f.app.prepareToQuit(within: .milliseconds(100))
        #expect(ContinuousClock.now - started < .seconds(30))
        #expect(f.provider.reports.last?.kind == .stop, "sent all the same")
    }

    // MARK: Profiles (task 7, review 1)

    /// Ann (resumed at launch, on the fixture's server) plays a title at
    /// 5 min; Ben uses another server.
    private func annPlaying() async throws -> (f: Fixture, ann: Profile, ben: Profile) {
        let base = try fixture()
        let other = FakeProvider.makeDescriptor(name: "Other")
        var ann = Profile(name: "Ann", color: Profiles.colors[0], origin: .manual)
        ann.connections = [base.provider.descriptor.id]
        var ben = Profile(name: "Ben", color: Profiles.colors[1], origin: .manual)
        ben.connections = [other.id]
        var config = ProfilesConfig()
        (config.enabled, config.mode, config.askOnStartup, config.lastProfile, config.profiles) = (true, .local, false, ann.id, [ann, ben])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-player-\(UUID().uuidString)")
        let store = try Store(paths: Paths(root: root))
        try store.saveServers([base.provider.descriptor, other])
        try store.saveProfiles(config)
        let secrets = MemoryBackend()
        for d in [base.provider.descriptor, other] { try Secrets.storeToken("t", for: d.id, in: secrets) }
        let (provider, engines, clock, report) = (base.provider, ScriptedEngines(), ManualClock(), Self.report())
        let app = try AppModel(
            paths: Paths(root: root), secrets: secrets,
            makeProvider: { d, _, _ in d.id == provider.descriptor.id ? provider : FakeProvider(descriptor: d) },
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: clock, catalog: app.catalog, audioSession: SilentAudioSession())
            }
        )
        await app.start()
        #expect(app.profiles.activeID == ann.id)
        ScreenAwake.silenceForTests()
        let model = PlayerModel(app: app, intent: PlayIntent(item: base.main, startMs: 0, lookForPrerolls: false), clock: clock)
        let f = Fixture(app: app, model: model, provider: provider, engines: engines, clock: clock, main: base.main)
        model.start()
        await play(f, at: 300_000)
        return (f, ann, ben)
    }

    /// A title of Ann's plays when the app switches to Ben (from another
    /// window, D4): it stops with its Stop report to Ann's server, and what
    /// it leaves, even once its window closes after the switch, never lands
    /// in Ben's flags or patches (Review Focus 3).
    @Test func aSwitchWhileATitlePlaysLeavesNothingOfItInTheNewProfile() async throws {
        let (f, _, ben) = try await annPlaying()
        let (app, provider, model) = (f.app, f.provider, f.model)
        _ = try await app.switchProfile(ben.id, pin: nil, plexPin: nil)
        let stop = try #require(provider.reports.last)
        #expect(stop.kind == .stop, "stopped as the switch began, on Ann's server")
        #expect(stop.positionMs == 300_000)

        // The window's player closes once the switch is through.
        model.leave()
        await settle()
        #expect(app.overrides.isEmpty)
        #expect(app.playbackPatches.isEmpty)
    }

    /// Someone else in use without a switch (Settings › Profiles: multi-user
    /// off): the title stops first, its Stop report going to Ann's server,
    /// and nothing of it lands after the reset.
    @Test func aProfileChangeOutsideASwitchStopsTheTitleBeforeTheReset() async throws {
        let (f, _, _) = try await annPlaying()
        let reports = f.provider.reports.count
        try await f.app.changeProfiles { (p) async throws(FlickError) in
            try await p.configure(enabled: false, mode: .local, askOnStartup: true, pin: nil)
        }
        #expect(f.app.profiles.activeID == nil)
        await until("Stop report") { f.provider.reports.count > reports }
        let stop = try #require(f.provider.reports.last)
        #expect(stop.kind == .stop)
        #expect(stop.positionMs == 300_000)
        f.model.leave()
        await settle()
        #expect(f.app.overrides.isEmpty)
        #expect(f.app.playbackPatches.isEmpty)
    }

    /// A toggle sent under Ann that the server answers once Ben is in is
    /// not recorded for Ben.
    @Test func aToggleAnsweredAfterASwitchIsDropped() async throws {
        let f = try fixture()
        await f.app.catalog.add(f.provider)
        let item = MediaItem(id: f.main, kind: .movie, title: "Title")
        f.provider.delay = .milliseconds(300)
        let toggle = Task { await f.app.toggle(.favorite, of: item) }
        await until("toggle sent") { f.provider.callCount("setFavorite") == 1 }
        await f.app.resetForProfile()
        await toggle.value
        #expect(f.app.overrides.isEmpty)
    }

    // MARK: Another window (D8)

    /// Window B takes the one session over while A's Up Next counts down:
    /// A stops, and nothing it does reaches B's title.
    @Test func aDisplacedPlayerNeverActsOnTheSessionAgain() async throws {
        let f = try fixture(kind: .episode, withNext: true)
        await started(f)
        await play(f, at: 1_775_000)
        await until("countdown") { f.model.countdown == 5 }
        let other = f.ref("other")
        ScreenAwake.silenceForTests()
        let b = PlayerModel(app: f.app, intent: PlayIntent(item: other, startMs: 0, lookForPrerolls: false), clock: f.clock)
        b.start()
        await until("B loads") { f.engine.loads.count == 2 }
        await until("A displaced") { f.model.displaced }
        #expect(f.model.countdown == nil)
        #expect(f.model.phase == .idle)
        #expect(f.model.chromeVisible)
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 0))
        await until("B playing") { b.phase == .playing }
        f.clock.advance(by: .seconds(10))
        await settle()
        #expect(f.engine.loads.count == 2, "A's countdown never plays its next episode")
        #expect(f.model.intent.item == f.main)
        #expect(f.app.player.nowPlaying.item == other)

        let commands = f.engine.commands.count
        f.model.pickSubtitle(streamIndex: nil)
        f.model.seek(by: PlaybackFlow.seekStepMs)
        f.model.togglePause()
        #expect(f.engine.commands.count == commands, "nothing from A reaches B's title")
        await f.model.pickQuality(4_000_000)
        #expect(f.engine.loads.count == 2)
        f.model.leave()
        #expect(f.app.player.snapshot.phase == .playing, "leaving A does not stop B")
        #expect(f.app.playbackPatches[f.main]?.generation == 1, "A's progress is committed once")
    }

    /// Review I1: window B opens the title window A plays. B takes the
    /// session over (ownership is by play, not by item): A is displaced
    /// and shows no picture; only B's commands reach the engine; closing A
    /// stops nothing and sends no report for B's playback.
    @Test func aSecondWindowOnTheSameTitleTakesTheSessionOver() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        #expect(f.model.ownsSession)
        ScreenAwake.silenceForTests()
        let b = PlayerModel(app: f.app, intent: PlayIntent(item: f.main, startMs: 0, lookForPrerolls: false), clock: f.clock)
        b.start()
        await until("B loads") { f.engine.loads.count == 2 }
        await until("A displaced") { f.model.displaced }
        #expect(!f.model.ownsSession)
        #expect(f.model.snapshot == nil, "A shows nothing of B's playback")
        #expect(f.app.player.owner == b.owner)
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 0))
        await until("B playing") { b.phase == .playing }
        #expect(b.ownsSession)
        #expect(!b.displaced)

        let commands = f.engine.commands.count
        f.model.togglePause()
        f.model.seek(by: PlaybackFlow.seekStepMs)
        f.model.pickSubtitle(streamIndex: nil)
        #expect(f.engine.commands.count == commands, "nothing from A reaches B's playback")
        b.togglePause()
        #expect(f.engine.commands.count == commands + 1, "B's command does")

        let stops = f.provider.reports.filter { $0.kind == .stop }.count
        f.model.leave()
        await settle()
        #expect(f.app.player.current != nil, "closing A leaves B's playback")
        #expect(f.app.player.snapshot.phase != .idle)
        #expect(f.provider.reports.filter { $0.kind == .stop }.count == stops, "and sends no Stop for it")
        #expect(b.ownsSession)
        b.leave()
        #expect(f.app.player.snapshot.phase == .idle)
    }

    // MARK: Settings while playing

    /// T19 (fail closed): a refused network policy is reverted in the open
    /// player too. Its values reached the session while they were shown
    /// (mpv's buffer, the settings a relaunch starts from); after the
    /// revert, the engine and the session have the policy in force again.
    @Test func aRefusedNetworkPolicyIsRevertedInTheOpenPlayer() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 60_000)
        let applied = f.app.settings.network
        var bad = applied
        bad.bufferMib = 400
        bad.proxy = "ftp://nowhere"
        f.app.settings.network = bad
        #expect(f.engine.applies.last?.network.bufferMib == 400, "shown, so applied at once")
        await f.app.settingsSettled()
        #expect(f.app.settings.network == applied, "the settings show the policy in force")
        #expect(f.engine.applies.last?.network == applied, "mpv has it again")
        #expect(f.app.player.lastSettings?.network == applied)
        #expect(f.app.player.current?.requestedSettings.network == applied, "a relaunch starts from it")
    }

    // MARK: Menu actions

    /// A quality reload starts from 0 before it seeks back: no automatic skip there.
    @Test func aReloadNeverSkipsFromItsZero() async throws {
        let recap = Marker(kind: .recap, startMs: 0, endMs: 8_000)
        let f = try fixture(intent: { PlayIntent(item: $0, startMs: 300_000, lookForPrerolls: false) }, markers: [recap]) { $0.playback.skipIntro = .auto }
        await started(f)
        await until("load") { f.engines.made.last?.loads.count == 1 }
        f.engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: 300_000))
        await until("playing") { f.model.phase == .playing && f.model.positionMs == 300_000 }
        #expect(!f.engine.commands.contains(.seekAbsolute(ms: 8_000)), "a resume does not skip from the session's 0 either")
        await until("markers") { f.model.markers == [recap] }
        await f.model.pickQuality(4_000_000)
        #expect(f.engine.loads.count == 2)
        await settle()
        #expect(!f.engine.commands.contains(.seekAbsolute(ms: 8_000)), "the 0 of a load is not the title's position")
        f.engine.emit(.fileLoaded, .position(ms: 300_000), .playbackRestart)
        await until("playing") { f.model.phase == .playing && f.model.positionMs == 300_000 }
        #expect(!f.engine.commands.contains(.seekAbsolute(ms: 8_000)))
    }

    /// Fill (a pinch) outlives a reload: the new load gets it again.
    @Test func fillIsSentAgainAfterAReload() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        f.model.toggleFill()
        #expect(f.model.fill)
        #expect(f.engine.commands.last == .setFill(true))
        await f.model.pickQuality(4_000_000)
        #expect(f.engine.loads.count == 2)
        f.engine.emit(.fileLoaded, .position(ms: 300_000), .playbackRestart)
        await until("fill sent again") { f.engines.made.flatMap(\.commands).filter { $0 == .setFill(true) }.count == 2 }
    }

    /// The delays go to the engine at once, within ±10 s, and again after a reload.
    @Test func delaysAreClampedAndSentAgainAfterAReload() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        f.model.setAudioDelay(250)
        f.model.setSubtitleDelay(-60_000)
        #expect(f.model.audioDelayMs == 250)
        #expect(f.model.subtitleDelayMs == -10_000)
        #expect(f.engine.commands.suffix(2) == [.setAudioDelay(ms: 250), .setSubtitleDelay(ms: -10_000)])
        await f.model.pickQuality(4_000_000)
        f.engine.emit(.fileLoaded, .position(ms: 300_000), .playbackRestart)
        await until("delays sent again") {
            let sent = f.engines.made.flatMap(\.commands)
            return sent.filter { $0 == .setAudioDelay(ms: 250) }.count == 2 && sent.filter { $0 == .setSubtitleDelay(ms: -10_000) }.count == 2
        }
    }

    @Test func networkLimitReloadsButDisplayLimitAppliesLive() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 300_000)
        f.model.pickDisplayLimit(720)
        #expect(f.app.settings.video.maxResolution == 720)
        #expect(f.engine.applies.last?.video.maxResolution == 720)
        #expect(f.engine.loads.count == 1, "nothing is reloaded")

        await f.model.pickQuality(4_000_000)
        #expect(f.app.settings.playback.maxBitrate == 4_000_000)
        #expect(f.engine.loads.count == 2)
        #expect(f.engine.loads.last?.startMs == 300_000, "restarts where it was")
        await f.model.pickQuality(4_000_000)
        #expect(f.engine.loads.count == 2, "the same cap changes nothing")
    }

    /// The desktop's remote model: with the controls hidden, the first press
    /// only shows them (left / right still seek at once, select pauses); on
    /// the timeline, left / right step 10 s and up opens the menu.
    @Test func theFirstKeyWithHiddenControlsOnlyShowsThem() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        await until("hide timer") { f.clock.pending == 1 }
        f.clock.advance(by: PlaybackFlow.hideAfter)
        await until("hidden") { !f.model.chrome }
        let sent = f.engine.commands.count
        #expect(f.model.handle(.move(.down), onTimeline: false) == .focusTimeline)
        #expect(f.model.chrome)
        #expect(f.engine.commands.count == sent, "nothing but the controls")
        #expect(!f.model.menuOpen)

        #expect(f.model.handle(.move(.right), onTimeline: true) == .handled)
        #expect(f.engine.commands.last == .seekRelative(ms: 10_000))
        #expect(f.model.handle(.move(.left), onTimeline: false) == .ignored, "off the timeline, arrows move focus")
        #expect(f.model.handle(.move(.up), onTimeline: true) == .handled)
        #expect(f.model.menuOpen)
        #expect(f.model.handle(.back, onTimeline: true) == .focusTimeline, "Back closes the menu first")
        #expect(!f.model.menuOpen && !f.model.closed)
        #expect(f.model.handle(.activate, onTimeline: true) == .handled)
        #expect(f.engine.commands.last == .togglePause)
        #expect(f.model.handle(.activate, onTimeline: false) == .ignored)
        #expect(f.model.handle(.back, onTimeline: false) == .handled)
        #expect(f.model.closed)
    }

    /// The player menu (`PlayerMenu.tsx`): Back or Left on a page returns
    /// to the root; a menu opens on its root, and closes on the page it shows.
    @Test func playerMenuBackAndLeftReturnToTheRoot() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        f.model.menuOpen = true
        f.model.menuPage = .audio
        let sent = f.engine.commands.count
        #expect(f.model.handle(.move(.left), onTimeline: true) == .handled)
        #expect(f.model.menuPage == .root && f.model.menuOpen)
        #expect(f.engine.commands.count == sent, "Left on a page never seeks")
        f.model.menuPage = .info
        #expect(f.model.handle(.back, onTimeline: false) == .handled)
        #expect(f.model.menuPage == .root && f.model.menuOpen)
        #expect(f.model.handle(.move(.left), onTimeline: false) == .ignored, "on the root, Left moves focus")
        f.model.menuPage = .quality
        f.model.menuOpen = false
        #expect(f.model.menuPage == .quality, "the card fades out as it is")
        f.model.menuOpen = true
        #expect(f.model.menuPage == .root, "a menu opened again starts on its root")
    }

    /// A finger that drifted a little while clicking (a 6 s preview) is no
    /// swipe: the edge click still steps 10 s and the centre click pauses.
    @Test func aTinyDriftLeavesTheClicksAlone() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        f.model.beginScrub()
        f.model.moveScrub(dx: 0.04)
        #expect(f.model.scrub != nil)
        var sent = f.engine.commands.count
        #expect(f.model.handle(.move(.right), onTimeline: true) == .handled)
        #expect(f.model.scrub == nil)
        #expect(f.engine.commands.count == sent + 1)
        #expect(f.engine.commands.last == .seekRelative(ms: PlaybackFlow.seekStepMs))

        f.model.beginScrub()
        f.model.moveScrub(dx: 0.04)
        sent = f.engine.commands.count
        #expect(f.model.handle(.activate, onTimeline: true) == .handled)
        #expect(f.model.scrub == nil)
        #expect(f.engine.commands.last == .togglePause)
        #expect(f.engine.commands.count == sent + 1, "play / pause, no seek")
    }

    /// tvOS's swipe preview (`scrub`): Back drops it before anything else,
    /// without seeking (the player stays open); select seeks to its target
    /// as any seek does (`seek(to:)`: in a room, the room hears it).
    @Test func backCancelsWithoutSeeking() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        let sent = f.engine.commands.count
        f.model.beginScrub()
        f.model.moveScrub(dx: 0.5)
        #expect(f.model.scrub?.targetMs == 175_000, "a quarter of the surface: 75 s")
        #expect(f.model.handle(.move(.right), onTimeline: true) == .handled)
        #expect(f.model.handle(.move(.left), onTimeline: true) == .handled)
        #expect(f.engine.commands.count == sent, "a swipe that also comes as a move never seeks ±10 s")
        #expect(f.model.scrub?.targetMs == 175_000)
        #expect(f.model.handle(.back, onTimeline: true) == .handled)
        #expect(f.model.scrub == nil)
        #expect(f.model.positionMs == 100_000)
        #expect(f.engine.commands.count == sent, "nothing reaches the session")
        #expect(!f.model.closed, "Back only dropped the preview")

        f.model.beginScrub()
        f.model.moveScrub(dx: 0.5)
        #expect(f.model.handle(.activate, onTimeline: true) == .handled)
        #expect(f.model.scrub == nil)
        #expect(f.engine.commands.last == .seekAbsolute(ms: 175_000))
        #expect(f.model.positionMs == 175_000)
    }

    /// tvOS's info panel: Back on a Playback page returns to its list, then
    /// closes the panel (focus back on the timeline) before anything else.
    @Test func backClosesTheInfoPanelFirst() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        f.model.infoPanelOpen = true
        f.model.menuPage = .info
        #expect(f.model.panelOpen)
        #expect(f.model.handle(.back, onTimeline: false) == .handled)
        #expect(f.model.menuPage == .root && f.model.infoPanelOpen, "a Playback page returns to its list")
        #expect(f.model.handle(.back, onTimeline: false) == .focusTimeline)
        #expect(!f.model.infoPanelOpen && !f.model.closed)
    }

    /// *Volume Boost* and *Boost* are saved and applied to the engine at once;
    /// audio and video tracks go to the engine by its id.
    @Test func playerMenuBoostAppliesLive() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 0)
        let applied = f.engine.applies.count
        f.model.setBoost(true)
        f.model.setBoostPercent(400)
        #expect(f.app.settings.audio.volumeBoost)
        #expect(f.app.settings.audio.volumeBoostPercent == 300, "clamped to 110–300")
        #expect(f.engine.applies.count == applied + 2)
        #expect(f.engine.applies.last?.audio.volumeBoostPercent == 300)
        f.model.selectTrack(.audio, engineID: 2)
        #expect(f.engine.commands.last == .selectTrack(.audio, engineID: 2))
    }

    @Test func seekStepsTenSecondsAndJumpsAtOnce() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        f.model.seek(by: PlaybackFlow.seekStepMs)
        #expect(f.engine.commands.last == .seekRelative(ms: 10_000))
        #expect(f.model.positionMs == 110_000)
        f.model.seek(by: -PlaybackFlow.seekStepMs)
        #expect(f.model.positionMs == 100_000)
        f.model.seek(to: 5_000_000)
        #expect(f.model.positionMs == 1_800_000, "within the title")
    }

    /// What the bar reads instead of the timeline: `durationMs` changes with
    /// the duration only, `seeks` (the playhead glides) with a seek here or a
    /// jump the engine reports (a room's seek), never with playback.
    @Test func durationAndSeeksMoveOnlyWithTheirOwnCause() async throws {
        let f = try fixture()
        await started(f)
        await play(f, at: 100_000)
        #expect(f.model.durationMs == 1_800_000)
        let seeks = f.model.seeks
        for step in 1...4 {
            f.clock.advance(by: .milliseconds(250))
            f.engine.emit(.position(ms: 100_000 + step * 250))
        }
        await until("reports") { f.model.positionMs == 101_000 }
        #expect(f.model.seeks == seeks, "playing is no seek")
        f.model.seek(by: PlaybackFlow.seekStepMs)
        #expect(f.model.seeks == seeks + 1)
        f.engine.emit(.position(ms: 600_000))
        await until("the engine's jump") { f.model.positionMs == 600_000 }
        #expect(f.model.seeks == seeks + 2)
        f.engine.emit(.duration(ms: 1_900_000))
        await until("new duration") { f.model.durationMs == 1_900_000 }
        #expect(f.model.seeks == seeks + 2)
    }

    // MARK: Window (handoff, full screen)

    /// M4: the Skip button goes with the error screen ("Playback stopped").
    @Test func skipIsHiddenUnderTheErrorScreen() async throws {
        let intro = Marker(kind: .intro, startMs: 10_000, endMs: 40_000)
        let f = try fixture(markers: [intro]) { $0.playback.skipIntro = .button }
        await started(f)
        await play(f, at: 1_000)
        await until("markers") { f.model.markers == [intro] }
        f.engine.emit(.position(ms: 12_000))
        await until("skip button") { f.model.skipButtonVisible }
        f.engine.emit(.endFileError("boom"))
        await until("error") { f.model.error != nil }
        #expect(f.model.showsSkip, "the marker is still active")
        #expect(!f.model.skipButtonVisible)
        f.model.poke()
        #expect(!f.model.skipButtonVisible, "not with the controls either")
    }

    #if os(macOS)
    /// M3: the player closes while the window is going full screen. AppKit
    /// would ignore a toggle then, so the window is given back once the
    /// change ends, by an object that outlives the screen meanwhile.
    @Test func closingDuringAFullScreenChangeGivesTheWindowBackOnceItEnds() async throws {
        let f = try fixture()
        let window = FakeFullscreenWindow()
        var screen: WindowFullscreen? = WindowFullscreen()
        weak let owned = screen
        f.model.fullscreen = true
        screen?.attach(window, model: f.model)
        #expect(window.toggles == 1, "Fullscreen on play")
        screen?.restore()
        #expect(window.toggles == 1, "nothing while the change is under way")
        screen = nil
        #expect(owned != nil, "kept until the change ends")
        window.full = true
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        await until("given back") { window.toggles == 2 }
        #expect(owned == nil, "released once done")

        // No change under way: the window is given back at once.
        let g = try fixture()
        let other = FakeFullscreenWindow()
        let direct = WindowFullscreen()
        direct.attach(other, model: g.model)
        other.full = true
        direct.restore()
        #expect(other.toggles == 1)
    }
    #endif

    /// The desktop's `handoff`: the next episode plays in place, so the
    /// window stays full screen and Picture in Picture stays on. *Fullscreen
    /// on play* (macOS, D13) asks once, when the playback opens, not again
    /// for the episodes that follow it.
    @Test func switchingEpisodeKeepsFullscreenAndPiP() async throws {
        let f = try fixture(kind: .episode, withNext: true) { $0.playback.fullscreenOnPlay = true }
        await started(f)
        #if os(macOS)
        #expect(f.model.fullscreen, "Fullscreen on play")
        #else
        #expect(!f.model.fullscreen, "always full screen elsewhere (D13)")
        f.model.fullscreen = true
        #endif
        f.model.miniPlayer = true
        #expect(f.model.pipActive)
        await play(f, at: 600_000)
        await until("adjacent") { f.model.next != nil }
        f.model.playNext()
        #expect(f.model.intent.item == f.ref(Self.next))
        #expect(f.model.fullscreen)
        #expect(f.model.pipActive)
        await play(f, load: 2)
        #expect(f.model.fullscreen && f.model.pipActive, "still, once the next episode plays")
        f.model.fullscreen = false
        f.model.switchTo(f.main)
        #expect(!f.model.fullscreen, "left full screen stays left: Fullscreen on play is for the opening only")
    }

    /// The mini player (macOS's Picture in Picture button): Up Next and Skip
    /// give way, subtitles are enlarged (`set_pip`), the keys drive the
    /// transport and Back returns to the full player, never out of it.
    @Test func miniPlayerEnlargesSubtitlesAndBackReturnsToTheFullPlayer() async throws {
        let f = try fixture(kind: .episode, withNext: true, markers: [Marker(kind: .intro, startMs: 0, endMs: 60_000)])
        await started(f)
        await play(f, at: 10_000)
        await until("skip") { f.model.skipButtonVisible }
        f.model.menuOpen = true
        f.model.miniPlayer = true
        #expect(f.model.pipActive && !f.model.menuOpen)
        #expect(!f.model.skipButtonVisible)
        #expect(f.engine.pips.last == true)
        #expect(f.model.handle(.move(.right), onTimeline: false) == .handled)
        #expect(f.engine.commands.last == .seekRelative(ms: PlaybackFlow.seekStepMs))
        #expect(f.model.handle(.move(.up), onTimeline: false) == .ignored, "no menu in the mini player")
        #expect(!f.model.menuOpen)
        #expect(f.model.handle(.back, onTimeline: false) == .focusTimeline)
        #expect(!f.model.miniPlayer && !f.model.closed)
        #expect(f.engine.pips.last == false)
        // Leaving from the mini player gives the subtitles back too.
        f.model.miniPlayer = true
        f.model.leave()
        #expect(f.engine.pips.last == false)
        #expect(f.model.closed)
    }

    /// Back closes the Episodes panel and gives focus to its button
    /// (`PlayerView.tsx`: `focusKey(EPISODES_BUTTON)`); then leaves full
    /// screen (Escape on macOS); then leaves the player.
    @Test func backClosesEpisodesOnTheirButtonThenLeavesFullScreenThenThePlayer() async throws {
        let f = try fixture(kind: .episode)
        await started(f)
        await play(f, at: 100_000)
        f.model.fullscreen = true
        f.model.episodesOpen = true
        #expect(f.model.handle(.back, onTimeline: false) == .focusEpisodes)
        #expect(!f.model.episodesOpen && f.model.fullscreen)
        #expect(f.model.handle(.back, onTimeline: true) == .handled)
        #expect(!f.model.fullscreen && !f.model.closed)
        #expect(f.model.handle(.back, onTimeline: true) == .handled)
        #expect(f.model.closed)
    }
}

// MARK: - Scripted engine

/// A `PlayerEngine` that records what the session asks and emits what the
/// test gives it.
@MainActor
final class ScriptedEngine: PlayerEngine {
    let kind: EngineKind
    let events: AsyncStream<EngineEvent>
    let videoLayer = CALayer()
    /// The system player's: a real `AVPlayerLayer` content source, as
    /// `AVPlayerEngine` gives; mpv has none.
    let pictureInPicture: PictureInPictureSource?
    var appliedOptions: [AppliedOption] { [] }
    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let fails: () -> Bool

    private(set) var loads: [EngineLoad] = []
    private(set) var commands: [PlayerCommand] = []
    private(set) var applies: [Settings] = []

    init(kind: EngineKind, fails: @escaping () -> Bool) {
        self.kind = kind
        self.fails = fails
        pictureInPicture = kind == .native ? PictureInPictureSource(AVPictureInPictureController.ContentSource(playerLayer: AVPlayerLayer())) : nil
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
    }

    func emit(_ events: EngineEvent...) {
        for event in events { continuation.yield(event) }
    }

    func load(_ load: EngineLoad) throws(FlickError) {
        if fails() { throw .playback("the clip cannot be opened") }
        loads.append(load)
    }

    func send(_ command: PlayerCommand) throws(FlickError) {
        if case .stop = command { return stop() }
        commands.append(command)
    }

    /// The `pip` flag of each `apply` (subtitles ×2.2 in Picture in Picture).
    private(set) var pips: [Bool] = []
    func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool) {
        applies.append(settings)
        pips.append(pip)
    }
    func correctVideoOutput(_ plan: VideoOutputPlan, display: DisplayCapabilities?) {}
    func fallBackToPCM(exclusive: Bool) {}
    func stats() -> LiveStats { LiveStats() }
    /// What `liveTiming` answers (watch-together tests set it).
    var timing: LiveTiming?
    func liveTiming() -> LiveTiming? { timing }
    func stop() {}
    func shutdown() { continuation.finish() }
}

@MainActor
final class ScriptedEngines: EngineFactory {
    private(set) var made: [ScriptedEngine] = []
    /// Loads that fail before the next one succeeds.
    var loadFailures = 0

    func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine {
        let engine = ScriptedEngine(kind: kind) { [unowned self] in
            guard loadFailures > 0 else { return false }
            loadFailures -= 1
            return true
        }
        made.append(engine)
        return engine
    }
}

/// The window moves Flick Frame asked for (`FrameWindow.setFullscreen`).
@MainActor
final class FrameMoves {
    var asked: [Bool] = []
}

/// No audio session in tests.
struct SilentAudioSession: PlaybackAudioSession {
    func activate() async {}
    func deactivate() async {}
}

#if os(macOS)
/// A window for `WindowFullscreen` and `MiniPlayerWindow`: counts toggles;
/// the test sets the state.
@MainActor
final class FakeFullscreenWindow: MiniPlayerHost {
    static let initialMinSize = CGSize(width: 480, height: 320)
    var full = false
    private(set) var toggles = 0
    var isFullScreen: Bool { full }
    func toggleFullScreen() { toggles += 1 }

    var frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var screenFrame: CGRect?
    var screenFrames: [CGRect] = []
    var level: NSWindow.Level = .normal
    var minSize = initialMinSize
    var showsWindowButtons = true
    var isZoomed = false
    private(set) var fronted = 0
    func place(_ frame: CGRect) { self.frame = frame }
    func zoom() { isZoomed.toggle() }
    func bringToFront() { fronted += 1 }
}
#endif

/// The AirPlay route, set by the test.
@MainActor
private final class SimulatedRoutes: AirPlayRouteSource {
    var route: AirPlayRoute? { didSet { onChange?() } }
    var videoOnReceiver = false { didSet { onChange?() } }
    var onChange: (@MainActor () -> Void)?
    func watch(_ engine: (any PlayerEngine)?) {}
}
