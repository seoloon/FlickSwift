import CoreGraphics
import Observation

/// A window's focus for the keyboard's arrows and the game controllers on
/// macOS and iPad (Norigin's focus in `DESK/ui/src/nav/spatial.ts`, the
/// modality of `input.ts`): its targets (`flickFocusable(activate:)`), the
/// one focused, and whether that shows. Only the top layer (a dialog, the
/// profile picker, the quick switch) is reachable. tvOS keeps its own focus
/// engine and has no targets.
@MainActor @Observable final class SpatialFocus {
    /// The focused target, kept while its target is away (disabled for a moment).
    private(set) var current: AnyHashable?
    /// A key or a controller drives the UI (`modality === "keys"`): the
    /// focus shows. The pointer hides it (`pointerUsed`).
    private(set) var active = false
    /// A text field has the keys (`FlickTextField`): left / right and
    /// activate stay with it; up and down still leave (`input.ts`).
    @ObservationIgnored var typing = false
    /// A PIN pad has the keys (`PinPad`): Backspace erases a digit there,
    /// never Back (`PinPad.tsx` claims it before the app's key routing).
    @ObservationIgnored var erasing = false
    /// The highest layer with a target: the only one reachable. A target
    /// below it neither shows the focus nor takes keys.
    private(set) var topLayer = 0

    private struct Target {
        let id: AnyHashable
        var frame: CGRect
        var layer: Int
        var activate: @MainActor () -> Void
        /// When it first registered: ties go to the earlier one.
        let order: Int
    }

    /// Updated at every frame change while scrolling: O(1) per registration.
    @ObservationIgnored private var targets: [AnyHashable: Target] = [:]
    @ObservationIgnored private var registered = 0
    /// How many targets each layer has (`topLayer`).
    @ObservationIgnored private var layers: [Int: Int] = [:]
    /// Each layer's last focused target: closing a dialog lands back where it opened (`TvDialog`).
    @ObservationIgnored private var remembered: [Int: AnyHashable] = [:]

    /// Adds `id`, or updates its frame (window coordinates), layer and action.
    func register(_ id: AnyHashable, frame: CGRect, layer: Int, activate: @escaping @MainActor () -> Void) {
        if let old = targets[id] {
            targets[id] = Target(id: id, frame: frame, layer: layer, activate: activate, order: old.order)
            guard old.layer != layer else { return }
            count(old.layer, -1)
        } else {
            registered += 1
            targets[id] = Target(id: id, frame: frame, layer: layer, activate: activate, order: registered)
        }
        count(layer, 1)
    }

    func unregister(_ id: AnyHashable) {
        guard let old = targets.removeValue(forKey: id) else { return }
        count(old.layer, -1)
    }

    private func count(_ layer: Int, _ delta: Int) {
        let n = (layers[layer] ?? 0) + delta
        layers[layer] = n > 0 ? n : nil
        let top = layers.keys.max() ?? 0
        if top != topLayer { topLayer = top }
    }

    /// Moves toward `direction` (`moveFocus`): from the focused target, else
    /// to the top layer's remembered or first one. Whether it took the move.
    @discardableResult
    func move(_ direction: InputAction.Direction) -> Bool {
        if typing && (direction == .left || direction == .right) { return false }
        let reachable = self.reachable
        guard !reachable.isEmpty else { return false }
        active = true
        let frames = reachable.map { (id: $0.id, frame: $0.frame) }
        if let from = reachable.first(where: { $0.id == current }) {
            let others = frames.filter { $0.id != from.id }
            if let next = SpatialNav.next(from: from.frame, toward: direction, among: others) { focus(next, layer: from.layer) }
        } else if let layer = reachable.first?.layer {
            let back = remembered[layer].flatMap { id in reachable.first { $0.id == id }?.id }
            if let next = back ?? SpatialNav.first(among: frames) { focus(next, layer: layer) }
        }
        return true
    }

    /// Runs the shown focused target's action (A, Return). Whether there was one.
    @discardableResult
    func activate() -> Bool {
        guard !typing, active, let target = reachable.first(where: { $0.id == current }) else { return false }
        target.activate()
        return true
    }

    /// The pointer moved or a finger touched: the focus hides, and stays where it is.
    func pointerUsed() {
        if active { active = false }
    }

    /// The top layer's targets, in registration order.
    private var reachable: [Target] {
        targets.values.filter { $0.layer == topLayer }.sorted { $0.order < $1.order }
    }

    private func focus(_ id: AnyHashable, layer: Int) {
        current = id
        remembered[layer] = id
    }
}
