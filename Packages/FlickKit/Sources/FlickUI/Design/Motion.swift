import SwiftUI

/// The motion vocabulary of `lib/motion.ts`. Springs use the raw
/// stiffness / damping / mass of the desktop (`interpolatingSpring`).
enum Motion {
    /// Focus lift, presses, small state changes: 420 / 32 / 0.7.
    static let focus = Animation.interpolatingSpring(mass: 0.7, stiffness: 420, damping: 32)
    /// Panels, sheets, layout moves: 260 / 30.
    static let panel = Animation.interpolatingSpring(mass: 1, stiffness: 260, damping: 30)
    /// Highlight sliding between tabs: 500 / 40.
    static let pill = Animation.interpolatingSpring(mass: 1, stiffness: 500, damping: 40)
    /// Content entering a screen.
    static let enter = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.45)
    /// Ambient backdrop crossfade.
    static let ambient = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 1.1)

    /// `nil` (no animation) when *Animations = 0* or the OS asks to reduce motion.
    static func reduced(_ animation: Animation, intensity: Double, reduceMotion: Bool) -> Animation? {
        (reduceMotion || intensity <= 0) ? nil : animation
    }
}

extension EnvironmentValues {
    /// `settings.appearance.animationIntensity`; task 12 injects it.
    @Entry var animationIntensity: Double = 1
}

private struct FlickAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.reduced(animation, intensity: intensity, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// `.animation` that honours *Animations = 0* and Reduce Motion.
    func flickAnimation<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(FlickAnimation(animation: animation, value: value))
    }
}
