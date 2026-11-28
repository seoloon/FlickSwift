import SwiftUI

/// Four-digit PIN on glass. The digits are focusable keys (Siri Remote); a
/// physical keyboard's digits and Backspace work too. A wrong PIN shakes the
/// dots and clears them; a lockout shows its countdown (`PinPad.tsx`).
struct PinPad: View {
    var title: String
    var hint: String?
    var onSubmit: (String) async -> PinResult
    var onCancel: (() -> Void)?

    init(title: String, hint: String? = nil, onSubmit: @escaping (String) async -> PinResult, onCancel: (() -> Void)? = nil) {
        self.title = title
        self.hint = hint
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    static let length = 4

    @State private var pin = ""
    @State private var busy = false
    @State private var locked = 0
    @State private var shakes = 0
    @FocusState private var focused: Bool
    /// tvOS: the key under the Siri Remote's focus; starts on "5" like the desktop.
    @FocusState private var focusedKey: String?
    @Environment(\.spatialFocus) private var spatialFocus

    private var blocked: Bool { busy || locked > 0 }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 6) {
                Text(title).font(.flick(size: 24, weight: .bold)).tracking(-0.4)
                Text(locked > 0 ? L("Too many attempts. Try again in \(locked) s.") : (hint ?? ""))
                    .font(.flick(size: 15)).foregroundStyle(.white.opacity(0.6))
                    .frame(minHeight: 21)
                    .multilineTextAlignment(.center)
            }
            dots
            keys
        }
        .padding(4)
        .focusable(!isTV)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { press in
            if let digit = press.characters.first, press.characters.count == 1, digit.isASCII, digit.isNumber {
                add(String(digit))
            } else if press.key == .delete {
                erase()
            } else {
                return .ignored
            }
            return .handled
        }
        #if !os(iOS)
        .onExitCommand { onCancel?() }
        #endif
        .onAppear { if isTV { focusedKey = "5" } else { focused = true } }
        // Backspace is the pad's while it has the keys (`KeyboardInput`), as `FlickTextField`'s typing.
        .onChange(of: focused) { _, now in
            if now { Task { if focused { spatialFocus?.erasing = true } } } else { spatialFocus?.erasing = false }
        }
        .onDisappear { spatialFocus?.erasing = false }
        .task(id: locked) {
            guard locked > 0 else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { locked -= 1 }
        }
        .onChange(of: pin) { _, value in if value.count == Self.length { submit(value) } }
    }

    private var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    private var dots: some View {
        HStack(spacing: 16) {
            ForEach(0..<Self.length, id: \.self) { i in
                Circle()
                    .fill(.white.opacity(i < pin.count ? 1 : 0.2))
                    .frame(width: 14, height: 14)
                    .scaleEffect(i < pin.count ? 1 : 0.7)
                    .flickAnimation(Motion.focus, value: i < pin.count)
            }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: shakes) { view, x in view.offset(x: x) } keyframes: { _ in
            // `x: [0, -14, 12, -8, 6, 0]` over 0.42 s.
            KeyframeTrack {
                for x in [-14.0, 12, -8, 6, 0] { LinearKeyframe(x, duration: 0.084) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(pin.count) of \(Self.length) digits"))
    }

    private var keys: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { col in
                        let digit = String(row * 3 + col)
                        PinKey(label: digit, dimmed: blocked, focus: $focusedKey) { add(digit) }
                    }
                }
            }
            GridRow {
                Color.clear.frame(width: 72.ui, height: 72.ui)
                PinKey(label: "0", dimmed: blocked, focus: $focusedKey) { add("0") }
                PinKey(label: L("Delete"), icon: "delete.left", dimmed: blocked, focus: $focusedKey, action: erase)
            }
        }
    }

    private func add(_ digit: String) {
        guard !blocked, pin.count < Self.length else { return }
        pin += digit
    }

    private func erase() {
        guard !blocked else { return }
        pin = String(pin.dropLast())
    }

    private func submit(_ value: String) {
        busy = true
        Task {
            let result = await onSubmit(value)
            if result == .ok { return } // the parent moves on
            if case .locked(let seconds) = result { locked = seconds }
            shakes += 1
            try? await Task.sleep(for: .milliseconds(420))
            pin = ""
            busy = false
        }
    }
}

private struct PinKey: View {
    var label: String
    var icon: String?
    /// Dimmed while a check runs or the pad is locked. Never `.disabled`: on tvOS a
    /// disabled button leaves the focus chain and the remote loses its place.
    var dimmed: Bool
    var focus: FocusState<String?>.Binding
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            FlickInteractive { active in
                Group {
                    if let icon { Image(systemName: icon).font(.flick(size: 24, weight: .semibold)) }
                    else { Text(label).font(.flick(size: 24, weight: .semibold).monospacedDigit()) }
                }
                .foregroundStyle(active ? .black : .white)
                .frame(width: 72.ui, height: 72.ui)
                .background(Circle().fill(active ? Color.white : .white.opacity(0.08)))
                .scaleEffect(active ? 1.1 : 1)
                .flickAnimation(Motion.focus, value: active)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.92))
        .flickFocusable(activate: action)
        .focused(focus, equals: label)
        .opacity(dimmed ? 0.4 : 1)
        .accessibilityLabel(label)
    }
}
