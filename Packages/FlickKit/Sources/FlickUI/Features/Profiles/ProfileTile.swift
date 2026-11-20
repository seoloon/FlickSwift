import SwiftUI
import FlickCore

/// One person on the picker: a big avatar that lifts like a tvOS poster, the
/// name, where their accounts come from (`ProfileTile.tsx`). `selected` keeps
/// it lifted and ringed (the profile being opened); `dimmed` fades the
/// others; `overlay` is drawn around the avatar (the loading ring).
struct ProfileTile<Overlay: View>: View {
    var card: ProfileCard
    var selected: Bool
    var dimmed: Bool
    var index: Int
    var onEdit: (() -> Void)?
    var action: () -> Void
    @ViewBuilder var overlay: () -> Overlay

    init(card: ProfileCard, selected: Bool = false, dimmed: Bool = false, index: Int = 0, onEdit: (() -> Void)? = nil,
         action: @escaping () -> Void, @ViewBuilder overlay: @escaping () -> Overlay) {
        self.card = card
        self.selected = selected
        self.dimmed = dimmed
        self.index = index
        self.onEdit = onEdit
        self.action = action
        self.overlay = overlay
    }

    @State private var appeared = false
    @State private var sheen = CGPoint(x: 0.3, y: 0.2)
    @State private var tileSize = CGSize(width: 176, height: 220)
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            FlickFocusHover { focused, hovering in
                let lifted = focused || hovering || selected
                VStack(spacing: 16) {
                    avatar(lifted: lifted, focused: focused || selected)
                    Text(card.name)
                        .font(.system(size: 18, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(lifted ? .white : .white.opacity(0.8))
                        .flickAnimation(Motion.focus, value: lifted)
                    AccountPills(accounts: card.accounts).padding(.top, -8)
                }
                .frame(width: 176)
                .onGeometryChange(for: CGSize.self, of: \.size) { tileSize = $0 }
                #if !os(tvOS)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { sheen = CGPoint(x: p.x / max(tileSize.width, 1), y: p.y / max(tileSize.height, 1)) }
                }
                #endif
            }
        }
        .buttonStyle(FlickPressStyle())
        .flickFocusable()
        .opacity(appeared ? (dimmed ? 0.55 : 1) : 0)
        .offset(y: appeared ? 0 : 24)
        .scaleEffect(appeared ? 1 : 0.92)
        .blur(radius: appeared ? 0 : 8)
        .animation(Motion.reduced(Motion.panel.delay(Double(index) * 0.06), intensity: intensity, reduceMotion: reduceMotion), value: appeared)
        .flickAnimation(Motion.panel, value: dimmed)
        .onAppear { appeared = true }
        .contextMenu { if let onEdit { Button(L("Edit"), action: onEdit) } }
        .accessibilityLabel(card.locked ? L("\(card.name), PIN protected") : card.name)
    }

    private func avatar(lifted: Bool, focused: Bool) -> some View {
        ZStack {
            ProfileAvatar(card: card, size: 144)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.10), .clear], center: UnitPoint(x: sheen.x, y: sheen.y), startRadius: 0, endRadius: 100))
                .opacity(lifted ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: lifted)
                .allowsHitTesting(false)
            Circle().strokeBorder(.white, lineWidth: 4).padding(-4).opacity(focused ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: focused)
            overlay()
            if card.locked {
                Image(systemName: "lock.fill").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.black.opacity(0.7)))
                    .frame(width: 144, height: 144, alignment: .bottomTrailing)
                    .padding(4)
            }
        }
        .frame(width: 144, height: 144)
        .shadow(color: .black.opacity(lifted ? 0.85 : 0.6), radius: lifted ? 30 : 15, y: lifted ? 30 : 12)
        .scaleEffect(lifted ? 1.1 : 1)
        .offset(y: lifted ? -6 : 0)
        .flickAnimation(Motion.focus, value: lifted)
    }
}

extension ProfileTile where Overlay == EmptyView {
    init(card: ProfileCard, selected: Bool = false, dimmed: Bool = false, index: Int = 0, onEdit: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.init(card: card, selected: selected, dimmed: dimmed, index: index, onEdit: onEdit, action: action) { EmptyView() }
    }
}
