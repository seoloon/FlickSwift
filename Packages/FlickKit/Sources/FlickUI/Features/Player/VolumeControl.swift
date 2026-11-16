import SwiftUI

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
    /// Keyboard / remote focus is shown (the desktop's `showFocus`).
    var keys: Bool
    var setVolume: (Int) -> Void
    var setMuted: (Bool) -> Void

    @State private var draft: Int?
    @State private var release: Task<Void, Never>?
    @State private var sent: Int?
    @State private var hovering = false

    /// The value given up on, 700 ms after the last change.
    static let draftHold = Duration.milliseconds(700)
    static let keyStep = 5

    private var shown: Int { draft ?? (muted ? 0 : min(100, max(0, Int(volume.rounded())))) }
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
            .frame(height: thick ? 6 : 4)
            .frame(maxHeight: .infinity)
            .flickAnimation(Motion.focus, value: thick)
        }
        .padding(.horizontal, 12)
        .frame(width: 96, height: 36)
        .background(Capsule().fill(.white).opacity(showFocus ? 1 : 0))
        .animation(.easeInOut(duration: 0.2), value: showFocus)
        .scaleEffect(showFocus ? 1.08 : 1)
        .flickAnimation(Motion.focus, value: showFocus)
        .contentShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel(L("Volume"))
        .accessibilityValue(Text(verbatim: "\(shown)"))
        .accessibilityAdjustableAction { direction in
            change(shown + (direction == .increment ? Self.keyStep : -Self.keyStep))
        }
        #if os(tvOS)
        Button { setMuted(!muted) } label: { track }
            .buttonStyle(FlickPressStyle(pressedScale: 1))
            .focused(focus, equals: .volume)
            .onMoveCommand { direction in
                if direction == .left { change(shown - Self.keyStep) }
                if direction == .right { change(shown + Self.keyStep) }
            }
        #else
        GeometryReader { geo in
            track.gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                change(Double(drag.location.x - 12) / Double(geo.size.width - 24) * 100)
            })
        }
        .frame(width: 96, height: 36)
        .onHover { hovering = $0 }
        .focusable()
        .focused(focus, equals: .volume)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            change(shown + (press.key == .leftArrow ? -Self.keyStep : Self.keyStep))
            return .handled
        }
        #endif
    }

    private func change(_ value: Double) { change(Int(value.rounded())) }

    /// The bar takes `value` at once; the engine gets it (unmuting first when it goes up).
    private func change(_ value: Int) {
        let next = min(100, max(0, value))
        draft = next
        if sent != next {
            sent = next
            setVolume(next)
        }
        release?.cancel()
        release = Task {
            do { try await Task.sleep(for: Self.draftHold) } catch { return }
            draft = nil
            sent = nil
        }
    }
}
