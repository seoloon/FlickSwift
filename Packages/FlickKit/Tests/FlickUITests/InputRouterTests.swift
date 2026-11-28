import Testing
import Foundation
import FlickCore
import FlickStorage
@testable import FlickUI

/// The handler stack of `DESK/ui/src/nav/input.ts` and the actions it carries.
@MainActor @Suite struct InputRouterTests {
    @MainActor private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    @Test func latestHandlerWinsAndFallsBack() {
        let router = InputRouter()
        let heard = Box<[String]>([])
        router.fallback = { heard.value.append("fallback \($0)"); return true }
        let first = router.on { action in
            guard action == .back else { return false }
            heard.value.append("first")
            return true
        }
        var second: InputRouter.Token? = router.on { action in
            guard action == .back else { return false }
            heard.value.append("second")
            return true
        }
        #expect(router.dispatch(.back))
        #expect(heard.value == ["second"], "the most recent first")
        router.dispatch(.activate)
        #expect(heard.value.last == "fallback activate", "nobody took it")
        second = nil
        router.dispatch(.back)
        #expect(heard.value.last == "first", "a released token leaves the stack")
        first.cancel()
        router.dispatch(.back)
        #expect(heard.value.last == "fallback back")
        withExtendedLifetime(second) {}
    }

    /// R-C4-1: the launch intro's handler stays ahead of handlers that
    /// join later (Flick Frame's bar appears under the intro).
    @Test func pinnedHandlerStaysAhead() {
        let router = InputRouter()
        let intro = router.on(pinned: true) { _ in true }
        let heard = Box(false)
        let bar = router.on { _ in heard.value = true; return true }
        router.dispatch(.tab(delta: 1))
        #expect(!heard.value, "swallowed")
        intro.cancel()
        router.dispatch(.tab(delta: 1))
        #expect(heard.value)
        withExtendedLifetime(bar) {}
    }

    @Test func bumpersSeekInThePlayerAndSwitchTabsElsewhere() {
        var mapper = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        let rb = mapper.step(GamepadSnapshot(rb: true), now: .zero)
        #expect(rb.count == 1)
        let (action, fallback) = rb[0]

        let router = InputRouter()
        let heard = Box<[InputAction]>([])
        let bar = router.on { action in
            guard case .tab = action else { return false }
            heard.value.append(action)
            return true
        }
        router.dispatch(action, orElse: fallback)
        #expect(heard.value == [.tab(delta: 1)], "no player: the tab bar")

        let player = router.on { action in
            guard case .seek = action else { return false }
            heard.value.append(action)
            return true
        }
        router.dispatch(action, orElse: fallback)
        #expect(heard.value == [.tab(delta: 1), .seek(seconds: 10)], "the player seeks, no tab switch")
        withExtendedLifetime((bar, player)) {}
    }

    @Test func viewButtonTogglesFlickFrame() async throws {
        var mapper = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        #expect(mapper.step(GamepadSnapshot(view: true), now: .zero).map(\.0) == [.menu])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-input-\(UUID().uuidString)")
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        app.frameWindow = FrameWindow(setFullscreen: { _ in }, sized: {})
        app.intro.cover = {}
        let window = Router()
        let router = InputRouter()
        router.fallback = InputRouter.global(app: app, window: window)
        #expect(router.dispatch(.menu))
        for _ in 0..<20_000 where !app.frame { await Task.yield() }
        #expect(app.frame == FrameMode.available, "on macOS and iPad; tvOS is always in it")

        // Back, which no screen took, is the window's.
        window.go(.search)
        window.go(.genre(.movie, "Drama"))
        #expect(router.dispatch(.back))
        #expect(window.current == .search)
        #expect(!router.dispatch(.move(.left)), "no spatial focus here: nothing takes the move")
    }
}
