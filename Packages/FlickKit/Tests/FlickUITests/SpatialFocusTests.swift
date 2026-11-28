import Testing
import Foundation
import FlickCore
import FlickStorage
@testable import FlickUI

/// A window's spatial focus: layers, activation, the pointer and text fields.
@MainActor @Suite struct SpatialFocusTests {
    @MainActor private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func frame(x: CGFloat, y: CGFloat = 0) -> CGRect { CGRect(x: x, y: y, width: 100, height: 100) }

    /// A dialog (layer 1) is open: the page under it (layer 0) is out of
    /// reach, and the first move lands on the dialog's first control.
    @Test func onlyTheTopLayerIsReachable() {
        let focus = SpatialFocus()
        let pressed = Box<[String]>([])
        focus.register("page", frame: frame(x: 0), layer: 0) { pressed.value.append("page") }
        focus.register("cancel", frame: frame(x: 300, y: 300), layer: 1) { pressed.value.append("cancel") }
        focus.register("ok", frame: frame(x: 500, y: 300), layer: 1) { pressed.value.append("ok") }
        #expect(focus.move(.right))
        #expect(focus.current == AnyHashable("cancel"), "not the page's button, though nearer the origin")
        focus.move(.left)
        #expect(focus.current == AnyHashable("cancel"), "the page's button lies left, under the dialog")
        focus.move(.right)
        #expect(focus.current == AnyHashable("ok"))
        focus.activate()
        #expect(pressed.value == ["ok"])

        // The dialog closes: back to the page.
        focus.unregister("cancel")
        focus.unregister("ok")
        focus.move(.down)
        #expect(focus.current == AnyHashable("page"))
    }

    @Test func activateCallsTheFocusedAction() {
        let focus = SpatialFocus()
        let pressed = Box<[String]>([])
        #expect(!focus.activate(), "nothing focused")
        focus.register("play", frame: frame(x: 0), layer: 0) { pressed.value.append("play") }
        focus.register("details", frame: frame(x: 120), layer: 0) { pressed.value.append("details") }
        #expect(!focus.activate(), "nothing focused yet")
        focus.move(.right)
        #expect(focus.current == AnyHashable("play"), "the first move lands on the first control")
        focus.move(.right)
        #expect(focus.activate())
        #expect(pressed.value == ["details"])
        // Re-registering (a new frame, a new action) keeps the focus on it.
        focus.register("details", frame: frame(x: 140), layer: 0) { pressed.value.append("details 2") }
        focus.activate()
        #expect(pressed.value == ["details", "details 2"])
    }

    /// The desktop's `pointer` modality: the focus hides and stays where it is.
    @Test func pointerUseHidesTheVirtualFocus() {
        let focus = SpatialFocus()
        let pressed = Box(0)
        focus.register("a", frame: frame(x: 0), layer: 0) { pressed.value += 1 }
        focus.register("b", frame: frame(x: 120), layer: 0) {}
        #expect(!focus.active, "hidden until a key or a controller")
        focus.move(.right)
        #expect(focus.active)
        focus.pointerUsed()
        #expect(!focus.active)
        #expect(focus.current == AnyHashable("a"))
        #expect(!focus.activate(), "Return / A never press a button nobody sees")
        #expect(pressed.value == 0)
        focus.move(.right)
        #expect(focus.active && focus.current == AnyHashable("b"), "the next key moves on from there")
    }

    /// `isTextInput` in `input.ts`: a focused text field keeps left / right
    /// and Return; up and down still leave it.
    @Test func typingInATextFieldKeepsKeys() {
        let focus = SpatialFocus()
        let pressed = Box(0)
        focus.register("field-row", frame: frame(x: 0), layer: 0) { pressed.value += 1 }
        focus.register("beside", frame: frame(x: 120), layer: 0) {}
        focus.register("below", frame: frame(x: 0, y: 120), layer: 0) {}
        focus.move(.right)
        focus.typing = true
        #expect(!focus.move(.left))
        #expect(!focus.move(.right))
        #expect(focus.current == AnyHashable("field-row"), "unchanged")
        #expect(!focus.activate())
        #expect(pressed.value == 0)
        #expect(focus.move(.down))
        #expect(focus.current == AnyHashable("below"))
        focus.typing = false
        focus.move(.up)
        #expect(focus.activate())
        #expect(pressed.value == 1)
    }

    /// iPad: the player's cover (layer 1) opens over a shell that stays
    /// enabled; the detail page's Play button keeps `current`, yet A in the
    /// player's menu never presses it.
    @Test func thePlayerCoverHidesTheShell() {
        let focus = SpatialFocus()
        let pressed = Box<[String]>([])
        focus.register("detail play", frame: frame(x: 0), layer: 0) { pressed.value.append("detail play") }
        focus.move(.down)
        #expect(focus.current == AnyHashable("detail play"))
        focus.register("menu row", frame: frame(x: 600, y: 400), layer: 1) { pressed.value.append("menu row") }
        #expect(focus.topLayer == 1)
        #expect(!focus.activate(), "the shell's button is under the cover")
        #expect(pressed.value.isEmpty)
        focus.move(.left)
        #expect(focus.current == AnyHashable("menu row"), "the first move lands on the cover, not on the shell")
        focus.activate()
        #expect(pressed.value == ["menu row"])
    }

    /// Equal scores go to the target registered first, even after it
    /// re-registers (a frame change while scrolling).
    @Test func tiesKeepTheRegistrationOrder() {
        let focus = SpatialFocus()
        focus.register("from", frame: frame(x: 0), layer: 0) {}
        // Both 50 pt off the centre line, 100 pt to the right: the same priority.
        focus.register("lower", frame: frame(x: 200, y: 50), layer: 0) {}
        focus.register("upper", frame: frame(x: 200, y: -50), layer: 0) {}
        focus.register("lower", frame: frame(x: 200, y: 50), layer: 0) {}
        focus.move(.right)
        #expect(focus.current == AnyHashable("from"), "closest to the origin")
        focus.move(.right)
        #expect(focus.current == AnyHashable("lower"))
    }

    /// `topLayer` follows what is registered, a target moving layer included.
    @Test func topLayerFollowsTheTargets() {
        let focus = SpatialFocus()
        #expect(focus.topLayer == 0)
        focus.register("page", frame: frame(x: 0), layer: 0) {}
        focus.register("dialog", frame: frame(x: 0), layer: 1) {}
        focus.register("pin", frame: frame(x: 0), layer: 2) {}
        #expect(focus.topLayer == 2)
        focus.register("pin", frame: frame(x: 0), layer: 1) {}
        #expect(focus.topLayer == 1)
        focus.unregister("dialog")
        #expect(focus.topLayer == 1, "the pin is still on 1")
        focus.unregister("pin")
        focus.unregister("pin")
        #expect(focus.topLayer == 0)
        focus.unregister("page")
        #expect(focus.topLayer == 0)
    }

    /// Router side: moves and A that no screen takes reach the spatial focus (`dispatch` in `input.ts`).
    @Test func unclaimedMovesReachTheSpatialFocus() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-spatial-\(UUID().uuidString)")
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        let focus = SpatialFocus()
        let pressed = Box(false)
        focus.register("only", frame: frame(x: 0), layer: 0) { pressed.value = true }
        let router = InputRouter()
        router.fallback = InputRouter.global(app: app, window: Router(), focus: focus)
        #expect(router.dispatch(.move(.down)))
        #expect(focus.current == AnyHashable("only"))
        #expect(router.dispatch(.activate))
        #expect(pressed.value)
    }
}
