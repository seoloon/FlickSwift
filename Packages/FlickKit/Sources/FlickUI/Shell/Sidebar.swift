import SwiftUI

/// The sidebar's width curve (`duration-500 ease-[cubic-bezier(0.32,0.72,0,1)]`).
let sidebarCurve = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.5)

extension AppModel {
    /// The sidebar's collapse button and View › Toggle Sidebar: it glides to its other width.
    func toggleSidebar(reduceMotion: Bool) {
        withAnimation(Motion.reduced(sidebarCurve, intensity: settings.appearance.animationIntensity, reduceMotion: reduceMotion)) {
            sidebarCollapsed.toggle()
        }
    }
}

/// Desktop navigation (macOS, iPad): a floating glass sidebar over the
/// artwork. Collapsed, it is exactly wide enough to centre the icons, which
/// therefore never move; the wordmark is clipped to its mark.
struct Sidebar: View {
    var items: [NavItem]
    var section: String
    var collapsed: Bool
    var go: (NavItem) -> Void
    var toggle: () -> Void
    /// Enters Flick Frame.
    var enterFrame: () -> Void

    @Environment(\.metrics) private var metrics
    @Namespace private var pills
    @State private var focusedID: String?

    /// 28 pt panel inside a 12 pt margin, 12 pt padding: items use 16 pt so
    /// their corners stay concentric.
    static let panelRadius: CGFloat = 28

    var body: some View {
        // Settings sits at the bottom, under the collapse button and Flick Frame.
        let main = items.filter { $0.id != "settings" }
        let settings = items.first { $0.id == "settings" }
        VStack(alignment: .leading, spacing: 4) {
            Brand(collapsed: collapsed)
            SidebarProfile(collapsed: collapsed)
            VStack(spacing: 2) {
                ForEach(main) { item in button(item) }
            }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                SidebarButton(id: "collapse", label: collapsed ? L("Expand Sidebar") : L("Collapse Sidebar"), icon: "sidebar.left",
                              active: false, collapsed: collapsed, pills: pills, focusedID: $focusedID, action: toggle)
                SidebarButton(id: "frame", label: L("Flick Frame"), icon: "arrow.up.left.and.arrow.down.right",
                              active: false, collapsed: collapsed, pills: pills, focusedID: $focusedID, action: enterFrame)
                if let settings { button(settings) }
            }
        }
        .padding(12)
        .frame(width: (collapsed ? metrics.sidebarCollapsedWidth : metrics.sidebarWidth) - 24, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
        .flickGlass(in: RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
        .padding(12)
        .flickAnimation(sidebarCurve, value: collapsed)
        .flickAnimation(Motion.pill, value: section)
        .flickAnimation(Motion.pill, value: focusedID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Main"))
    }

    private func button(_ item: NavItem) -> some View {
        SidebarButton(id: item.id, label: item.label, icon: item.icon, active: item.id == section, collapsed: collapsed,
                      pills: pills, focusedID: $focusedID) { go(item) }
    }
}

/// The wordmark; collapsed, the lettering slides under the edge and fades
/// while the mark stays put.
private struct Brand: View {
    var collapsed: Bool

    var body: some View {
        FlickWordmark(cropToMark: collapsed, title: "Flick")
            .frame(height: 19.2)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 20)
    }
}

private struct SidebarButton: View {
    var id: String
    var label: String
    var icon: String
    var active: Bool
    var collapsed: Bool
    var pills: Namespace.ID
    @Binding var focusedID: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(SidebarButtonStyle(id: id, label: label, icon: icon, active: active, collapsed: collapsed,
                                            pills: pills, focusedID: $focusedID))
            .flickFocusable(activate: action)
            .help(collapsed ? label : "")
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

private struct SidebarButtonStyle: ButtonStyle {
    var id: String
    var label: String
    var icon: String
    var active: Bool
    var collapsed: Bool
    var pills: Namespace.ID
    @Binding var focusedID: String?

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            Image(systemName: icon)
                .font(.flick(size: 16.5, weight: .medium))
                .frame(width: 18.4, height: 18.4)
                // The label never takes part in layout: collapsed, the item
                // keeps the panel's width and the icon does not move.
                .overlay(alignment: .leading) {
                    Text(label)
                        .font(.flick(size: 15, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 18.4 + 12)
                        .opacity(collapsed ? 0 : 1)
                        // Shown after the sidebar has opened; hidden at once.
                        .animation(collapsed ? .easeOut(duration: 0.15) : .easeOut(duration: 0.3).delay(0.2), value: collapsed)
                }
            .foregroundStyle(focused ? Color.black : (active || hovering) ? .white : .white.opacity(0.65))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                ZStack {
                    if hovering && !focused && !active { shape.fill(.white.opacity(0.07)) }
                    if active && !focused { shape.fill(.white.opacity(0.14)).matchedGeometryEffect(id: "active", in: pills) }
                    if focused {
                        shape.fill(.white)
                            .shadow(color: .black.opacity(0.7), radius: 15, y: 10)
                            .matchedGeometryEffect(id: "focus", in: pills)
                    }
                }
            }
            .contentShape(Rectangle())
            .touchTarget(CGSize(width: TouchTarget.minimum, height: 40))
            .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.04 : 1)
            .flickAnimation(Motion.focus, value: focused)
            .flickAnimation(.easeOut(duration: 0.2), value: hovering)
            .onChange(of: focused) { _, now in
                if now { focusedID = id } else if focusedID == id { focusedID = nil }
            }
        }
    }
}

#Preview {
    @Previewable @State var collapsed = false
    let items = NavItems.items(libraries: [], servers: [])
    ZStack(alignment: .leading) {
        LinearGradient(colors: [.purple, .black], startPoint: .topTrailing, endPoint: .bottomLeading)
        Sidebar(items: items, section: "home", collapsed: collapsed, go: { _ in }, toggle: { collapsed.toggle() }, enterFrame: {})
    }
    .frame(width: 900, height: 640)
}
