import SwiftUI

/// Gives its content "active" = keyboard / remote focus or pointer hover.
/// Place it inside a `Button` label / style body so `isFocused` is the button's.
struct FlickInteractive<Content: View>: View {
    @ViewBuilder var content: (_ active: Bool) -> Content
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let view = content(isEnabled && (isFocused || hovering))
        #if os(tvOS)
        view
        #else
        view.onHover { hovering = $0 }
        #endif
    }
}

/// Like `FlickInteractive`, with focus and hover kept apart: cards lift
/// further under focus than under the pointer, and settings rows only turn
/// white under focus.
struct FlickFocusHover<Content: View>: View {
    @ViewBuilder var content: (_ focused: Bool, _ hovering: Bool) -> Content
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let view = content(isEnabled && isFocused, isEnabled && hovering)
        #if os(tvOS)
        view
        #else
        view.onHover { hovering = $0 }
        #endif
    }
}

/// A button style that draws nothing itself: the label does, via `FlickInteractive`.
/// It only reports presses as a scale.
struct FlickPressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .flickAnimation(Motion.focus, value: configuration.isPressed)
    }
}

extension View {
    /// No system focus ring: the label draws focus itself. Buttons keep their
    /// native focusability (tvOS always; macOS / iPad with Full Keyboard
    /// Access), so Space / Return activate them. An extra `.focusable()` was
    /// checked at runtime on macOS (task 12): it made buttons take focus at
    /// window opening (drawn active) and swallowed Space / Return.
    func flickFocusable() -> some View {
        #if os(tvOS)
        self
        #else
        self.focusEffectDisabled()
        #endif
    }
}
