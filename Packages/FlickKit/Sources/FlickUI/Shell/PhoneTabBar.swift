import SwiftUI

/// iPhone navigation (and iPad in compact width): the same entries as the
/// sidebar on a glass bar at the bottom, ending with the active profile
/// (the quick switch, D4). The selection is a soft pill that slides between
/// tabs (`pill` spring); a focused tab turns white.
struct PhoneTabBar: View {
    var items: [NavItem]
    var section: String
    var go: (NavItem) -> Void

    @Namespace private var pills
    @State private var focusedID: String?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button { go(item) } label: { EmptyView() }
                    .buttonStyle(TabStyle(item: item, active: item.id == section, pills: pills, focusedID: $focusedID))
                    .flickFocusable { go(item) }
                    .accessibilityLabel(item.label)
                    .accessibilityAddTraits(item.id == section ? [.isSelected] : [])
            }
            TabBarProfile()
        }
        .padding(5)
        .flickGlass(in: Capsule())
        .flickAnimation(Motion.pill, value: section)
        .flickAnimation(Motion.pill, value: focusedID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Main"))
    }
}

private struct TabStyle: ButtonStyle {
    var item: NavItem
    var active: Bool
    var pills: Namespace.ID
    @Binding var focusedID: String?

    func makeBody(configuration: Configuration) -> some View {
        FlickInteractive { focused in
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .symbolVariant(active ? .fill : .none)
                    .font(.flick(size: 18, weight: .medium))
                    .frame(height: 22)
                Text(item.label)
                    .font(.flick(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(focused ? Color.black : active ? .white : .white.opacity(0.6))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                if active && !focused { Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "active", in: pills) }
                if focused {
                    Capsule().fill(.white).shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                        .matchedGeometryEffect(id: "focus", in: pills)
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.94 : focused ? 1.06 : 1)
            .flickAnimation(Motion.focus, value: focused)
            .flickAnimation(Motion.focus, value: configuration.isPressed)
            .onChange(of: focused) { _, now in
                if now { focusedID = item.id } else if focusedID == item.id { focusedID = nil }
            }
        }
    }
}

#Preview {
    let items = NavItems.items(libraries: [], servers: [])
    ZStack(alignment: .bottom) {
        LinearGradient(colors: [.orange, .black], startPoint: .top, endPoint: .bottom)
        PhoneTabBar(items: items, section: "home", go: { _ in }).padding(16)
    }
    .frame(width: 393, height: 500)
}
