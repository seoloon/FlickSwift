import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickCapabilities
import FlickPlayer
import FlickTestSupport
#if os(macOS)
import AppKit
#endif
@testable import FlickUI

/// Flick Frame on macOS and iPad (`lib/mode.ts`, `intro.test.ts`).
@MainActor @Suite struct FrameModeTests {
    @MainActor private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<20_000 where !condition() { await Task.yield() }
        #expect(condition(), "timed out waiting: \(what)")
    }

    private func settle() async {
        for _ in 0..<500 { await Task.yield() }
    }

    private func app() throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-frame-\(UUID().uuidString)")
        return try AppModel(paths: Paths(root: root), secrets: MemoryBackend(), makeSession: { app in
            PlayerSession(engines: ScriptedEngines(), capabilities: app.capabilities, catalog: app.catalog, audioSession: SilentAudioSession())
        })
    }

    // MARK: fullscreenSized (`intro.test.ts`)

    @Test func fullscreenSizedWaitsForTheScreenSize() async {
        let clock = ManualClock()
        let (changes, change) = AsyncStream<Void>.makeStream()
        let full = Box(false), done = Box(false)
        Task { await FrameMode.fullscreenSized(clock: clock, changes: changes) { full.value }; done.value = true }
        await until("cap timer") { clock.pending == 1 }
        clock.advance(by: .milliseconds(400))
        change.yield()
        await settle()
        #expect(!done.value, "a resize short of the screen's size")
        full.value = true
        change.yield()
        await until("sized") { done.value }
        await until("cap timer gone") { clock.pending == 0 }
    }

    @Test func fullscreenSizedResolvesAtOnceWhenFull() async {
        let clock = ManualClock()
        let (changes, _) = AsyncStream<Void>.makeStream(of: Void.self)
        await FrameMode.fullscreenSized(clock: clock, changes: changes) { true }
        #expect(clock.pending == 0, "no wait at all")
    }

    @Test func fullscreenSizedGivesUpAfterTheCap() async {
        let clock = ManualClock()
        let (changes, _) = AsyncStream<Void>.makeStream(of: Void.self)
        let done = Box(false)
        Task { await FrameMode.fullscreenSized(clock: clock, changes: changes) { false }; done.value = true }
        await until("cap timer") { clock.pending == 1 }
        clock.advance(by: .milliseconds(1499))
        await settle()
        #expect(!done.value)
        clock.advance(by: .milliseconds(1))
        await until("gave up") { done.value }
    }

    // MARK: toggleFrame (`mode.ts`)

    /// Entering covers the window with a held intro, switches underneath,
    /// waits for the window, then lets the intro play; leaving is at once.
    @Test func toggleFrameEntersBehindTheIntro() async throws {
        let app = try app()
        guard FrameMode.available else {
            await app.toggleFrame()
            #expect(!app.frame && app.intro.run == 0, "an iPhone and tvOS never toggle it")
            return
        }
        let calls = Box<[String]>([])
        app.frameWindow = FrameWindow(
            setFullscreen: { on in calls.value.append("fullscreen \(on), frame \(app.frame), held \(app.intro.held)") },
            sized: { calls.value.append("sized, held \(app.intro.held)") }
        )
        await app.toggleFrame()
        #expect(calls.value == ["fullscreen true, frame true, held true", "sized, held true"])
        #expect(app.frame)
        #expect(app.intro.run == 1, "one intro")
        #expect(app.intro.brief, "a mode switch covers and fades, without the animation")
        #expect(!app.intro.held, "released once the window is full screen")

        await app.toggleFrame()
        #expect(!app.frame)
        #expect(calls.value.last == "fullscreen false, frame false, held false")
        #expect(app.intro.run == 1, "leaving plays no intro")
    }

    /// Two presses before the Frame is on (a double click) start one intro.
    @Test func togglingTwiceWhileEnteringStartsOneIntro() async throws {
        let app = try app()
        guard FrameMode.available else { return }
        app.frameWindow = FrameWindow(setFullscreen: { _ in }, sized: {})
        let first = Task { await app.toggleFrame() }
        let second = Task { await app.toggleFrame() }
        await first.value
        await second.value
        #expect(app.frame, "the second press did not leave it either")
        #expect(app.intro.run == 1)
        #expect(!app.intro.held)
    }

    /// Start in Flick Frame: the launch intro is held from the start, the
    /// app waits for its window, then goes full screen under it and lets it play.
    @Test func startInFlickFrameWaitsForTheWindowUnderTheLaunchIntro() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-frame-\(UUID().uuidString)")
        let before = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        before.settings.general.startInMaxiFrame = true
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        guard FrameMode.available else {
            #expect(!app.intro.held, "an iPhone and tvOS never start in it")
            return
        }
        #expect(app.intro.held && app.intro.run == 0, "the launch intro, held, no run of its own")
        let calls = Box<[String]>([])
        app.frameWindow = FrameWindow(
            setFullscreen: { on in calls.value.append("fullscreen \(on)") },
            sized: { calls.value.append("sized, held \(app.intro.held)") },
            ready: { calls.value.append("ready, frame \(app.frame)") }
        )
        app.intro.cover = {}
        await app.start()
        await until("released") { !app.intro.held }
        #expect(calls.value == ["ready, frame false", "fullscreen true", "sized, held true"])
        #expect(app.frame && app.intro.run == 0)
    }

    #if os(macOS)
    /// Flick Frame came on while the player was open (the controller's View
    /// button): closing the player keeps the window full screen, where it
    /// would otherwise go back to how the player found it.
    @Test func closingThePlayerKeepsFrameFullscreen() throws {
        let app = try app()
        /// The player opens in a window, which then goes full screen.
        func opened() -> (FakeFullscreenWindow, WindowFullscreen, PlayerModel) {
            let window = FakeFullscreenWindow()
            let screen = WindowFullscreen()
            ScreenAwake.silenceForTests()
            let model = PlayerModel(app: app, intent: PlayIntent(item: ItemRef(server: ServerID(), key: "movie"), startMs: 0, lookForPrerolls: false))
            screen.attach(window, model: model)
            window.full = true
            NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
            return (window, screen, model)
        }

        let (framed, inFrame, first) = opened()
        inFrame.restore(keepingFull: true)
        #expect(framed.toggles == 0, "stays full screen")

        let (plain, outside, second) = opened()
        outside.restore()
        #expect(plain.toggles == 1, "outside Flick Frame, back to a window")
        withExtendedLifetime((first, second)) {}
    }

    /// The player opened in Flick Frame, then the person left the Frame
    /// (Exit Flick Frame, ⇧⌘F, View): closing the player leaves the window
    /// as it is, never back into full screen (`PlayerView.tsx`).
    @Test func closingThePlayerAfterLeavingFrameStaysWindowed() throws {
        let app = try app()
        app.frameWindow = FrameWindow(setFullscreen: { _ in }, sized: {})
        app.setFrame(true)
        let window = FakeFullscreenWindow()
        window.full = true
        let screen = WindowFullscreen()
        ScreenAwake.silenceForTests()
        let model = PlayerModel(app: app, intent: PlayIntent(item: ItemRef(server: ServerID(), key: "movie"), startMs: 0, lookForPrerolls: false))
        screen.attach(window, model: model)
        app.setFrame(false)
        window.full = false
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        screen.restore(keepingFull: false)
        #expect(window.toggles == 0, "full only because of the Frame")
        withExtendedLifetime(model) {}
    }
    #endif

    // MARK: Settings › General

    @Test func generalSectionComesFirst() {
        #expect(SettingsSection.allCases.first == .general)
        #expect(SettingsSection.general.title == "General")
        #expect(SettingsSection(param: "general") == .general)
        #expect(!SettingsSection.shown(personal: true).contains(.general), "not a profile's own")
        #if os(macOS)
        #expect(SettingsSection.shown(personal: false).first == .general)
        #elseif os(tvOS)
        #expect(!SettingsSection.shown(personal: false).contains(.general), "always in Flick Frame")
        #endif
    }
}
