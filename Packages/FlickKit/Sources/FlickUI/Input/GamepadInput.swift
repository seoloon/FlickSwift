import GameController
import FlickCore
#if os(macOS)
import AppKit
#endif

/// The game controllers (`installGamepad`): each connected one's
/// `extendedGamepad`, read at every change, goes through its own
/// `GamepadMapper` to the active window's `InputRouter`. Off while
/// Settings › Controls › *Use game controllers* is. On tvOS the system
/// already moves focus, selects, goes back and plays / pauses from a
/// controller: only the bumpers and View reach the router.
@MainActor final class GamepadInput {
    static let shared = GamepadInput()

    /// The active window's router (`attach`).
    private weak var router: InputRouter?
    private weak var app: AppModel?
    private var observing = false
    private var snapshots: [ObjectIdentifier: GamepadSnapshot] = [:]
    private var mappers: [ObjectIdentifier: GamepadMapper] = [:]
    private var repeating: Task<Void, Never>?
    private let origin = ContinuousClock.now

    /// The window of `router` became the active one: controllers drive it.
    func attach(_ router: InputRouter, app: AppModel) {
        self.router = router
        self.app = app
        guard !observing else { return }
        observing = true
        Self.observe()
        for controller in GCController.controllers() { Self.connect(controller) }
    }

    // MARK: The system's side, off the main actor (GameController calls these itself)

    private nonisolated static func observe() {
        _ = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
            guard let controller = note.object as? GCController else { return }
            GamepadInput.connect(controller)
        }
        _ = NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { note in
            guard let controller = note.object as? GCController else { return }
            let id = ObjectIdentifier(controller)
            MainActor.assumeIsolated { GamepadInput.shared.receive(nil, from: id) }
        }
    }

    private nonisolated static func connect(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        let id = ObjectIdentifier(controller)
        // On main, so the handler below may assume it.
        controller.handlerQueue = .main
        pad.valueChangedHandler = { pad, _ in
            let state = GamepadInput.snapshot(pad)
            MainActor.assumeIsolated { GamepadInput.shared.receive(state, from: id) }
        }
    }

    private nonisolated static func snapshot(_ pad: GCExtendedGamepad) -> GamepadSnapshot {
        GamepadSnapshot(dpad: SIMD2(Double(pad.dpad.xAxis.value), Double(pad.dpad.yAxis.value)),
                        leftStick: SIMD2(Double(pad.leftThumbstick.xAxis.value), Double(pad.leftThumbstick.yAxis.value)),
                        a: pad.buttonA.isPressed, b: pad.buttonB.isPressed, start: pad.buttonMenu.isPressed,
                        lb: pad.leftShoulder.isPressed, rb: pad.rightShoulder.isPressed,
                        view: pad.buttonOptions?.isPressed ?? false)
    }

    // MARK: Mapping

    /// A controller's new state (`nil`: it went away).
    private func receive(_ snapshot: GamepadSnapshot?, from id: ObjectIdentifier) {
        snapshots[id] = snapshot
        if snapshot == nil { mappers[id] = nil }
        tick()
    }

    /// Steps every controller, then waits for the next repeat of a held direction.
    private func tick() {
        repeating?.cancel()
        let settings = app?.settings.controller ?? ControllerSettings()
        guard settings.enabled else {
            mappers.removeAll()
            return
        }
        let now = ContinuousClock.now - origin
        for (id, snapshot) in snapshots {
            var mapper = mappers[id] ?? GamepadMapper(deadzone: settings.deadzone, swapConfirm: settings.swapConfirm)
            mapper.deadzone = settings.deadzone
            mapper.swapConfirm = settings.swapConfirm
            let actions = mapper.step(snapshot, now: now)
            mappers[id] = mapper
            send(actions)
        }
        guard let next = mappers.values.compactMap(\.nextRepeat).min() else { return }
        let at = origin + next
        repeating = Task { [weak self] in
            do { try await Task.sleep(until: at, clock: .continuous) } catch { return }
            self?.tick()
        }
    }

    private func send(_ actions: [(InputAction, fallback: InputAction?)]) {
        guard let router, !actions.isEmpty else { return }
        #if os(macOS)
        // A controller in use hides the pointer; moving the mouse brings it back.
        NSCursor.setHiddenUntilMouseMoves(true)
        #endif
        for (action, fallback) in actions where Self.routed(action) {
            router.dispatch(action, orElse: fallback)
        }
    }

    /// What the router hears from a controller here.
    private static func routed(_ action: InputAction) -> Bool {
        #if os(tvOS)
        switch action {
        case .seek, .tab, .menu: return true
        case .move, .activate, .back, .playPause: return false
        }
        #else
        return true
        #endif
    }
}
