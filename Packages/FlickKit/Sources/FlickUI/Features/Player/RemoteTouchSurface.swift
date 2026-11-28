#if os(tvOS)
import GameController

/// tvOS: the Siri Remote's touch surface while the player's timeline has
/// focus (`PlayerScreen`). Read as absolute positions
/// (`reportsAbsoluteDpadValues`), a finger resting on it (the dpad off 0)
/// reports how far it moved sideways between two readings (`onSwipe`,
/// −2…2 for the whole width); lifting it ends the swipe. The finger stays on
/// the surface to click, so a swipe only counts past `slop`: a click alone
/// still pauses.
@MainActor
final class RemoteTouchSurface {
    /// How far the finger goes (−2…2 units) before a swipe counts.
    /// shortcut: a guess at the remote's jitter, tune it on a real Siri Remote.
    static let slop = 0.08

    private var pad: GCMicroGamepad?
    private var onSwipe: @MainActor (Double) -> Void = { _ in }
    /// The finger's last x; `nil` while it is lifted.
    private var lastX: Double?
    /// How far the finger went since it landed, until that passes `slop`.
    private var travel = 0.0
    private var swiping = false
    /// No remote yet: waiting for one to connect.
    private var waiting: (any NSObjectProtocol)?

    /// Listens to the remote (a controller with no extended gamepad): the
    /// current one, else the first connected.
    func start(onSwipe: @escaping @MainActor (Double) -> Void) {
        self.onSwipe = onSwipe
        let remote = ([GCController.current].compactMap { $0 } + GCController.controllers())
            .first { $0.microGamepad != nil && $0.extendedGamepad == nil }
        guard let remote else {
            if waiting == nil { waiting = Self.waitForRemote(self) }
            return
        }
        guard let pad = remote.microGamepad, pad !== self.pad else { return }
        stop()
        self.pad = pad
        pad.reportsAbsoluteDpadValues = true
        // On main, so the handler may assume it.
        remote.handlerQueue = .main
        pad.valueChangedHandler = Self.handler(for: self)
    }

    func stop() {
        pad?.valueChangedHandler = nil
        pad?.reportsAbsoluteDpadValues = false
        pad = nil
        read(x: 0, touching: false)
        if let waiting { NotificationCenter.default.removeObserver(waiting) }
        waiting = nil
    }

    isolated deinit { stop() }

    // NotificationCenter calls this itself: built off the main actor.
    private nonisolated static func waitForRemote(_ surface: RemoteTouchSurface) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak surface] _ in
            MainActor.assumeIsolated { surface?.remoteConnected() }
        }
    }

    /// A controller connected while waiting: try again (`stop` ends the wait).
    private func remoteConnected() {
        if let waiting { NotificationCenter.default.removeObserver(waiting) }
        waiting = nil
        start(onSwipe: onSwipe)
    }

    // GameController calls this itself: built off the main actor.
    private nonisolated static func handler(for surface: RemoteTouchSurface) -> GCMicroGamepadValueChangedHandler {
        { [weak surface] pad, _ in
            let x = Double(pad.dpad.xAxis.value)
            let touching = x != 0 || pad.dpad.yAxis.value != 0
            MainActor.assumeIsolated { surface?.read(x: x, touching: touching) }
        }
    }

    private func read(x: Double, touching: Bool) {
        guard touching else {
            lastX = nil
            travel = 0
            swiping = false
            return
        }
        defer { lastX = x }
        guard let lastX else { return }
        let dx = x - lastX
        if swiping { return onSwipe(dx) }
        travel += dx
        guard abs(travel) > Self.slop else { return }
        swiping = true
        onSwipe(travel)
    }
}
#endif
