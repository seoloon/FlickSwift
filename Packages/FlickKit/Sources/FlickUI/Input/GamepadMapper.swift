/// One controller's state, as `GamepadInput` reads it from the system
/// (GameController's axes: y is positive up, from -1 to 1).
struct GamepadSnapshot: Equatable, Sendable {
    var dpad = SIMD2<Double>.zero
    var leftStick = SIMD2<Double>.zero
    /// The face buttons by position: A at the bottom, B on the right.
    var a = false
    var b = false
    /// Menu (Start).
    var start = false
    var lb = false
    var rb = false
    /// View (Options, Select).
    var view = false
}

/// The gamepad loop of `DESK/ui/src/nav/input.ts` (`installGamepad`),
/// without the device: each snapshot becomes actions. A press fires once;
/// a held direction repeats after 380 ms, then every 110 ms; nothing else
/// repeats. Each action comes with the one to send when nothing takes it
/// (the bumpers seek in the player, else switch tabs in Flick Frame).
struct GamepadMapper {
    static let repeatDelay = Duration.milliseconds(380)
    static let repeatRate = Duration.milliseconds(110)

    var deadzone: Double
    /// A and B exchanged (Nintendo layout: confirm on the right).
    var swapConfirm: Bool
    /// Each held button and when it fires again.
    private var held: [InputAction: Duration] = [:]

    init(deadzone: Double, swapConfirm: Bool) {
        self.deadzone = deadzone
        self.swapConfirm = swapConfirm
    }

    /// When the next repeat is due, while a direction is held.
    var nextRepeat: Duration? {
        held.filter { if case .move = $0.key { true } else { false } }.values.min()
    }

    mutating func step(_ s: GamepadSnapshot, now: Duration) -> [(InputAction, fallback: InputAction?)] {
        let (confirm, cancel) = swapConfirm ? (s.b, s.a) : (s.a, s.b)
        var out: [(InputAction, fallback: InputAction?)] = []
        fire(s.dpad.y > 0.5 || s.leftStick.y > deadzone, .move(.up), now: now, into: &out)
        fire(s.dpad.y < -0.5 || s.leftStick.y < -deadzone, .move(.down), now: now, into: &out)
        fire(s.dpad.x < -0.5 || s.leftStick.x < -deadzone, .move(.left), now: now, into: &out)
        fire(s.dpad.x > 0.5 || s.leftStick.x > deadzone, .move(.right), now: now, into: &out)
        fire(confirm, .activate, now: now, into: &out)
        fire(cancel, .back, now: now, into: &out)
        fire(s.start, .playPause, now: now, into: &out)
        fire(s.lb, .seek(seconds: -10), fallback: .tab(delta: -1), now: now, into: &out)
        fire(s.rb, .seek(seconds: 10), fallback: .tab(delta: 1), now: now, into: &out)
        fire(s.view, .menu, now: now, into: &out)
        return out
    }

    private mutating func fire(_ pressed: Bool, _ action: InputAction, fallback: InputAction? = nil, now: Duration,
                               into out: inout [(InputAction, fallback: InputAction?)]) {
        guard pressed else { return held[action] = nil }
        guard let next = held[action] else {
            out.append((action, fallback))
            held[action] = now + Self.repeatDelay
            return
        }
        guard case .move = action, now >= next else { return }
        out.append((action, nil))
        held[action] = now + Self.repeatRate
    }
}
