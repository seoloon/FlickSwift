import SwiftUI

extension EnvironmentValues {
    /// `settings.appearance.blur` (Frosted glass); task 12 injects it.
    @Entry var frostedGlass: Bool = true
}

enum GlassStyle: Sendable {
    /// `glass`: buttons, tab strips, fields, notices.
    case regular
    /// `glass-strong`: panels, menus, dialogs.
    case strong
}

private struct FlickGlass<S: InsettableShape>: ViewModifier {
    let style: GlassStyle
    let shape: S
    @Environment(\.frostedGlass) private var frosted

    func body(content: Content) -> some View {
        if frosted {
            switch style {
            case .regular: content.glassEffect(.regular, in: shape)
            case .strong: content.glassEffect(.regular.tint(.black.opacity(0.28)), in: shape)
            }
        } else {
            content
                .background(style == .strong ? Theme.glassStrongOpaque : Theme.glassOpaque, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.08), lineWidth: 1) }
        }
    }
}

extension View {
    /// Native glass when *Frosted glass* is on, an opaque surface when off.
    func flickGlass<S: InsettableShape>(_ style: GlassStyle = .regular, in shape: S) -> some View {
        modifier(FlickGlass(style: style, shape: shape))
    }

    func flickGlass(_ style: GlassStyle = .regular) -> some View {
        flickGlass(style, in: Capsule())
    }
}
