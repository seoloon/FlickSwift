import SwiftUI

enum FlickButtonVariant: Sendable { case primary, glass, ghost, danger }
enum FlickButtonSize: Sendable {
    case sm, md, lg, iconSmall, icon, iconLarge

    @MainActor fileprivate var height: CGFloat {
        switch self {
        case .sm, .iconSmall: 36.ui
        case .md, .icon: 44.ui
        case .lg, .iconLarge: 52.ui
        }
    }
    fileprivate var isIcon: Bool { self == .iconSmall || self == .icon || self == .iconLarge }
    fileprivate var padding: CGFloat { switch self { case .sm: 16; case .md: 20; case .lg: 28; default: 0 } }
    fileprivate var font: CGFloat { switch self { case .sm: 13; case .md: 15; default: 16 } }
    fileprivate var gap: CGFloat { switch self { case .sm: 6; case .md: 8; default: 10 } }
    fileprivate var iconSize: CGFloat {
        switch self {
        case .sm: 16
        case .md: 18.4
        case .lg: 20
        case .iconSmall: 18
        case .icon: 20
        case .iconLarge: 24
        }
    }
}

/// tvOS-style button: a pill on glass; active (focus or hover) it turns white
/// on black, grows to x1.08 on the `focus` spring and drops a deep shadow.
struct FlickButton: View {
    var title: String?
    var icon: String?
    var iconFilled: Bool
    var variant: FlickButtonVariant
    var size: FlickButtonSize
    var label: String?
    /// Turns the icon alone (the player's menu gear turns 90° while open).
    var iconRotation: Angle
    /// 0…1 of the pill darkened from the left (black 20 %), e.g. Up Next's
    /// countdown; `nil` draws nothing. Animate it from the caller.
    var fill: Double?
    var action: () -> Void
    /// Fills the width it is offered (`stretched()`).
    private var stretches = false

    init(_ title: String? = nil, icon: String? = nil, iconFilled: Bool = false,
         variant: FlickButtonVariant = .glass, size: FlickButtonSize = .md, label: String? = nil,
         iconRotation: Angle = .zero, fill: Double? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.iconFilled = iconFilled
        self.variant = variant
        self.size = size
        self.label = label
        self.iconRotation = iconRotation
        self.fill = fill
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            FlickInteractive { active in
                content(active: active)
            }
            .touchTarget(CGSize(width: size.isIcon ? size.height : TouchTarget.minimum, height: size.height))
        }
        .buttonStyle(FlickPressStyle())
        .tint(.white)
        .flickFocusable(activate: action)
        .accessibilityLabel(label ?? title ?? "")
        #if os(macOS)
        // An icon without its title says what it does on hover.
        .modifier(IconTooltip(text: size.isIcon || title == nil ? label : nil))
        #endif
    }

    /// Across the width it is offered: Play on the iPhone title page (`DetailPhone`).
    func stretched() -> FlickButton {
        var copy = self
        copy.stretches = true
        return copy
    }

    /// A primary button is white at rest, except on a television: there only
    /// focus paints a pill white, or Play and a focused Details would be two
    /// white pills told apart by an 8 % scale. It rests on brighter glass instead.
    private var whiteAtRest: Bool {
        #if os(tvOS)
        false
        #else
        variant == .primary
        #endif
    }

    private func foreground(active: Bool) -> Color {
        if active || whiteAtRest { return .black }
        switch variant {
        case .ghost: return .white.opacity(0.8)
        case .danger: return Theme.destructive
        default: return .white
        }
    }

    @ViewBuilder private func content(active: Bool) -> some View {
        HStack(spacing: size.gap) {
            if let icon {
                Image(systemName: iconFilled ? icon + ".fill" : icon)
                    .font(.flick(size: size.iconSize, weight: .semibold))
                    .rotationEffect(iconRotation)
                    .flickAnimation(Motion.apple(duration: 0.5), value: iconRotation)
            }
            if let title, !size.isIcon {
                Text(title).font(.flick(size: size.font, weight: .semibold)).lineLimit(1)
            }
        }
        .foregroundStyle(foreground(active: active))
        .padding(.horizontal, size.padding)
        .frame(width: size.isIcon ? size.height : nil, height: size.height)
        .frame(maxWidth: stretches ? .infinity : nil)
        .background {
            ZStack {
                if variant == .glass || variant == .danger || (variant == .primary && !whiteAtRest) { Color.clear.flickGlass() }
                if variant == .primary && !whiteAtRest { Capsule().fill(.white.opacity(0.18)) }
                Capsule().fill(.white).opacity(active || whiteAtRest ? 1 : 0)
                if let fill {
                    Rectangle().fill(.black.opacity(0.2))
                        .scaleEffect(x: min(1, max(0.001, fill)), anchor: .leading)
                        .clipShape(Capsule())
                }
            }
        }
        .shadow(color: .black.opacity(active ? 0.7 : 0), radius: 18, y: 16)
        .scaleEffect(active ? 1.08 : 1)
        .flickAnimation(Motion.focus, value: active)
        .modifier(DisabledDim())
    }
}

private struct DisabledDim: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(enabled ? 1 : 0.4) }
}

#Preview {
    VStack(spacing: 20) {
        HStack(spacing: 16) {
            FlickButton("Play", icon: "play", iconFilled: true, variant: .primary, size: .lg) {}
            FlickButton("Details", icon: "info.circle") {}
            FlickButton("More", variant: .ghost, size: .sm) {}
            FlickButton("Remove", icon: "trash", variant: .danger) {}
        }
        HStack(spacing: 16) {
            FlickButton(icon: "heart", size: .iconSmall, label: "Favourite") {}
            FlickButton(icon: "heart", size: .icon, label: "Favourite") {}
            FlickButton(icon: "heart", size: .iconLarge, label: "Favourite") {}
            FlickButton("Disabled") {}.disabled(true)
        }
    }
    .padding(60)
    .background(LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom))
}

#if os(macOS)
/// `.help` only when there is a tooltip to show (an icon without its title).
private struct IconTooltip: ViewModifier {
    var text: String?
    func body(content: Content) -> some View {
        if let text, !text.isEmpty { content.help(Text(verbatim: text)) } else { content }
    }
}
#endif
