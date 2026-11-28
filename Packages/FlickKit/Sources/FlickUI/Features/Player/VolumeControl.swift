import SwiftUI

/// The value being set on the volume bar (`VolumeControl` in
/// `PlayerView.tsx`): it shows at once and stands until 700 ms after the
/// last change, then the engine's value shows again. The engine only gets a
/// value it was not just sent. Pure, so the view's timer only calls `settle`.
struct VolumeDraft: Equatable, Sendable {
    /// The value given up on, 700 ms after the last change.
    static let hold = Duration.milliseconds(700)
    /// Left / right with keyboard or remote focus.
    static let step = 5

    /// The bar's value while the hand sets it; `nil`: the engine's.
    private(set) var value: Int?
    private var sent: Int?
    private var until: ContinuousClock.Instant?

    /// What the bar shows: the draft, else the engine's volume (0 when muted).
    func shown(engine volume: Double, muted: Bool) -> Int {
        value ?? (muted ? 0 : min(100, max(0, Int(volume.rounded()))))
    }

    /// Takes `value` (clamped to 0…100) at `now`; returns what to send the
    /// engine, `nil` when it already has it.
    mutating func change(to value: Int, at now: ContinuousClock.Instant) -> Int? {
        let next = min(100, max(0, value))
        self.value = next
        until = now + Self.hold
        guard sent != next else { return nil }
        sent = next
        return next
    }

    /// Gives the draft up once 700 ms passed since the last change (an
    /// earlier timer finds the hold extended and leaves it).
    mutating func settle(at now: ContinuousClock.Instant) {
        guard let until, now >= until else { return }
        value = nil
        sent = nil
        self.until = nil
    }

    /// One key step from `shown`, within 0…100.
    static func stepped(_ shown: Int, up: Bool) -> Int {
        min(100, max(0, shown + (up ? step : -step)))
    }
}

/// Mute and the volume bar, 0–100 (`VolumeControl` in `PlayerView.tsx`).
/// The bar follows the hand at once (spring 520 / 44) while the engine
/// catches up behind it: the value being set stands for 700 ms after the
/// last change, then the engine's value shows again. Left / right change it
/// by 5 while it has keyboard / remote focus.
///
/// tvOS has no pointer: the bar is one focusable element, select mutes, and
/// while it has focus the buttons beside it step aside (`capturing`) so left /
/// right reach the bar instead of moving focus.
struct VolumeControl: View {
    /// The engine's volume and mute.
    var volume: Double
    var muted: Bool
    var focus: FocusState<PlayerFocus?>.Binding
    /// Keyboard / remote focus is shown (the desktop's `showFocus`); the
    /// bar's own keys set it, as the player's do (`PlayerKeys`).
    @Binding var keys: Bool
    var setVolume: (Int) -> Void
    var setMuted: (Bool) -> Void

    @State private var draft = VolumeDraft()
    @State private var hovering = false
    /// The timer giving the draft up; each change replaces it (M5).
    @State private var settling: Task<Void, Never>?

    private var shown: Int { draft.shown(engine: volume, muted: muted) }
    private var focused: Bool { focus.wrappedValue == .volume }
    private var showFocus: Bool { focused && keys }

    var body: some View {
        HStack(spacing: 4) {
            #if !os(tvOS)
            FlickButton(icon: shown == 0 ? "speaker.slash" : "speaker.wave.2", iconFilled: true, variant: .ghost, size: .iconSmall,
                        label: muted ? L("Unmute") : L("Mute")) { setMuted(!muted) }
            #endif
            slider
        }
        .onDisappear {
            settling?.cancel()
            settling = nil
        }
    }

    @ViewBuilder private var slider: some View {
        let thick = showFocus || hovering
        let track = GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(showFocus ? Color.black.opacity(0.15) : Color.white.opacity(0.25))
                Capsule().fill(showFocus ? Color.black : Color.white)
                    .frame(width: geo.size.width * Double(shown) / 100)
                    .flickAnimation(Motion.volume, value: shown)
            }
            .frame(height: thick ? 6.ui : 4.ui)
            .frame(maxHeight: .infinity)
            .flickAnimation(Motion.focus, value: thick)
        }
        .padding(.horizontal, 12)
        .frame(width: 96.ui, height: 36.ui)
        .background(Capsule().fill(.white).opacity(showFocus ? 1 : 0))
        .animation(.easeInOut(duration: 0.2), value: showFocus)
        .scaleEffect(showFocus ? 1.08 : 1)
        .flickAnimation(Motion.focus, value: showFocus)
        .contentShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel(L("Volume"))
        .accessibilityValue(Text(verbatim: "\(shown)"))
        .accessibilityAdjustableAction { direction in
            change(VolumeDraft.stepped(shown, up: direction == .increment))
        }
        #if os(tvOS)
        Button { setMuted(!muted) } label: { track }
            .buttonStyle(FlickPressStyle(pressedScale: 1))
            .focused(focus, equals: .volume)
            .onMoveCommand { direction in
                if direction == .left { change(VolumeDraft.stepped(shown, up: false)) }
                if direction == .right { change(VolumeDraft.stepped(shown, up: true)) }
            }
        #else
        GeometryReader { geo in
            track.gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                change(Int((Double(drag.location.x - 12) / Double(geo.size.width - 24) * 100).rounded()))
            })
        }
        .frame(width: 96.ui, height: 36.ui)
        .onHover { hovering = $0 }
        .focusable()
        .focused(focus, equals: .volume)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            // The bar takes the arrows before the player sees them: it marks
            // the keyboard in use itself, so its focus shows.
            keys = true
            change(VolumeDraft.stepped(shown, up: press.key == .rightArrow))
            return .handled
        }
        #endif
    }

    /// The bar takes `value` at once; the engine gets it (unmuting first
    /// when it goes up); the draft is given up 700 ms after the last change.
    private func change(_ value: Int) {
        if let send = draft.change(to: value, at: .now) { setVolume(send) }
        settling?.cancel()
        settling = Task {
            do { try await Task.sleep(for: VolumeDraft.hold) } catch { return }
            draft.settle(at: .now)
        }
    }
}
