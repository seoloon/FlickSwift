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
    /// Keyboard focus on macOS / iPad (tvOS buttons are focusable already), no system ring.
    func flickFocusable() -> some View {
        #if os(tvOS)
        self
        #else
        self.focusable().focusEffectDisabled()
        #endif
    }
}
