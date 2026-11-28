#if !os(tvOS)
import GameController
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The keyboard for the spatial focus (`installKeyboard` in
/// `DESK/ui/src/nav/input.ts`), read through `GCKeyboard`: the arrows move,
/// Return activates, Space plays / pauses or else activates, Backspace goes
/// back (as the controller's B; a PIN pad keeps it), all through the active
/// window's `InputRouter`. While a text field has the keys only up and down
/// go (they leave it, `input.ts`); nothing with ⌘, ⌥ or ⌃ held, or while
/// the player is open (it reads its keys itself, `PlayerKeys`). Escape
/// stays with `BackCommands`.
@MainActor final class KeyboardInput {
    static let shared = KeyboardInput()

    private weak var router: InputRouter?
    private weak var window: Router?
    private weak var focus: SpatialFocus?
    private var observing = false
    /// The held arrow's repeats.
    private var repeating: Task<Void, Never>?
    private var held: Key?

    /// The keys read here, decided off the main actor.
    private enum Key: Equatable, Sendable {
        case arrow(InputAction.Direction)
        case enter
        case space
        case backspace
    }

    /// The window of `router` became the active one: the keyboard drives it.
    func attach(_ router: InputRouter, window: Router, focus: SpatialFocus) {
        self.router = router
        self.window = window
        self.focus = focus
        guard !observing else { return }
        observing = true
        #if os(macOS)
        Self.observe(resigning: NSApplication.didResignActiveNotification)
        #else
        Self.observe(resigning: UIApplication.willResignActiveNotification)
        #endif
        if let keyboard = GCKeyboard.coalesced { Self.connect(keyboard) }
    }

    // MARK: The system's side, off the main actor (GameController calls these itself)

    /// `resigning`: read on the main actor, where the app's names live.
    private nonisolated static func observe(resigning: Notification.Name) {
        _ = NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { note in
            guard let keyboard = note.object as? GCKeyboard else { return }
            KeyboardInput.connect(keyboard)
        }
        // A release while the app is in the background never arrives.
        _ = NotificationCenter.default.addObserver(forName: resigning, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeyboardInput.shared.stopRepeating() }
        }
    }

    private nonisolated static func connect(_ keyboard: GCKeyboard) {
        // On main, so the handler below may assume it.
        keyboard.handlerQueue = .main
        keyboard.keyboardInput?.keyChangedHandler = { input, _, code, pressed in
            guard let key = Self.key(code) else { return }
            let modifiers: [GCKeyCode] = [.leftGUI, .rightGUI, .leftAlt, .rightAlt, .leftControl, .rightControl]
            let modified = modifiers.contains { input.button(forKeyCode: $0)?.isPressed == true }
            MainActor.assumeIsolated { KeyboardInput.shared.receive(key, pressed: pressed, modified: modified) }
        }
    }

    private nonisolated static func key(_ code: GCKeyCode) -> Key? {
        switch code {
        case .upArrow: .arrow(.up)
        case .downArrow: .arrow(.down)
        case .leftArrow: .arrow(.left)
        case .rightArrow: .arrow(.right)
        case .returnOrEnter, .keypadEnter: .enter
        case .spacebar: .space
        case .deleteOrBackspace: .backspace
        default: nil
        }
    }

    // MARK: Routing

    private func receive(_ key: Key, pressed: Bool, modified: Bool) {
        guard pressed else {
            if held == key { stopRepeating() }
            return
        }
        guard !modified else { return }
        switch key {
        case .arrow(let direction):
            stopRepeating()
            guard send(.move(direction)) else { return }
            held = key
            repeating = Task { [weak self] in
                // GameController reports no repeats: the system's, at most one move per 70 ms (`REPEAT_MIN_MS`).
                try? await Task.sleep(for: Self.repeatDelay)
                // Each tick checks the key is still down: a lost release never repeats forever.
                while !Task.isCancelled, Self.isDown(direction), self?.send(.move(direction)) == true {
                    try? await Task.sleep(for: Self.repeatInterval)
                }
            }
        case .enter:
            send(.activate)
        case .space:
            send(.playPause, orElse: .activate)
        case .backspace:
            if focus?.erasing != true { send(.back) }
        }
    }

    /// Whether the keys go to the router now; then hands `action` over.
    @discardableResult
    private func send(_ action: InputAction, orElse fallback: InputAction? = nil) -> Bool {
        guard let router, let focus, window?.player == nil else { return false }
        // A text field keeps its keys; up and down leave it (`input.ts`, as `SpatialFocus.move`).
        if focus.typing && action != .move(.up) && action != .move(.down) { return false }
        router.dispatch(action, orElse: fallback)
        return true
    }

    private static func isDown(_ direction: InputAction.Direction) -> Bool {
        let code: GCKeyCode = switch direction {
        case .up: .upArrow
        case .down: .downArrow
        case .left: .leftArrow
        case .right: .rightArrow
        }
        return GCKeyboard.coalesced?.keyboardInput?.button(forKeyCode: code)?.isPressed == true
    }

    private func stopRepeating() {
        repeating?.cancel()
        repeating = nil
        held = nil
    }

    #if os(macOS)
    private static var repeatDelay: Duration { .seconds(NSEvent.keyRepeatDelay) }
    private static var repeatInterval: Duration { .seconds(max(NSEvent.keyRepeatInterval, 0.07)) }
    #else
    // shortcut: iPadOS exposes no key repeat settings, so its usual pace; read them if it ever does.
    private static let repeatDelay = Duration.milliseconds(400)
    private static let repeatInterval = Duration.milliseconds(70)
    #endif
}
#endif
