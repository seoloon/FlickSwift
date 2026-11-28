import SwiftUI

/// The pure logic of `TabBar.tsx`.
enum FrameTabs {
    /// Entries drawn as their icon alone.
    static let iconOnly: Set<String> = ["search", "settings"]

    /// The bar slides away once the page is scrolled, unless focus is in it.
    static func hidden(scrolled: Bool, focusInside: Bool) -> Bool {
        scrolled && !focusInside
    }

    /// The entry `delta` tabs from the active one, wrapping (controller bumpers).
    static func step(items: [NavItem], section: String, delta: Int) -> NavItem? {
        guard !items.isEmpty else { return nil }
        let index = max(items.firstIndex { $0.id == section } ?? -1, 0)
        let n = items.count
        return items[((index + delta) % n + n) % n]
    }
}

/// Flick Frame navigation (`TabBar.tsx`): a glass pill centred at the top,
/// over the page. It slides away once the page is scrolled past 40 pt and
/// comes back when focus moves into it. The mark, the entries, the active
/// profile, then *Exit Flick Frame* (`showsExit`, never on tvOS).
struct FrameTabBar: View {
    var items: [NavItem]
    var section: String
    var scrolled: Bool
    var showsExit: Bool
    /// A pushed page is on screen: it takes the remote's focus by default, not the active tab.
    var pushed = false
    var go: (NavItem) -> Void
    var exit: () -> Void
    /// The entry under focus (an item's id, "profile", "frame"), owned by
    /// the shell: Back from the page brings focus here.
    var focus: FocusState<String?>.Binding
    /// The shell's focus scope: tvOS lands on the active tab by default.
    var scope: Namespace.ID

    @Environment(\.introShowing) private var introShowing
    @Environment(Router.self) private var router: Router?
    @Namespace private var pills
    /// From the window's top to the bar's bottom: how far it slides away.
    @State private var travel: CGFloat = 0
    /// The spatial focus (arrows, controllers) is on an entry.
    @State private var spatialInside = false

    var body: some View {
        let hidden = FrameTabs.hidden(scrolled: scrolled, focusInside: focus.wrappedValue != nil || spatialInside)
        HStack(spacing: 4.ui) {
            FlickMark(title: "Flick")
                .frame(height: 20.ui)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.leading, 16.ui)
                .padding(.trailing, 8.ui)
            ForEach(items) { item in
                tab(id: item.id, label: item.label, icon: FrameTabs.iconOnly.contains(item.id) ? item.icon : nil,
                    active: item.id == section) { go(item) }
            }
            TabBarProfile()
                .focused(focus, equals: "profile")
            if showsExit {
                tab(id: "frame", label: L("Exit Flick Frame"), icon: "arrow.down.right.and.arrow.up.left", active: false, action: exit)
            }
        }
        .padding(6.ui)
        .flickGlass(in: Capsule())
        #if os(tvOS)
        // The whole width above the page: "up" from a control far left or right of the pill reaches it.
        .frame(maxWidth: .infinity)
        #endif
        .tvFocusSection()
        #if os(tvOS)
        // Coming up from the page lands on the active tab (`preferredChildFocusKey`).
        .defaultFocus(focus, section, priority: .userInitiated)
        #endif
        .flickAnimation(Motion.pill, value: section)
        .flickAnimation(Motion.pill, value: focus.wrappedValue)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Main"))
        .onPreferenceChange(SpatialFocusWithin.self) { inside in
            MainActor.assumeIsolated { spatialInside = inside }
        }
        #if os(tvOS)
        // 40 pt from the screen's top, not 30 under the 60 pt safe area.
        .padding(.top, 40)
        .ignoresSafeArea(edges: .top)
        #else
        .padding(.top, 24.ui)
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top } action: { travel = $0 }
        .opacity(hidden ? 0 : 1)
        .flickAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.3), value: hidden)
        // -140 % of the band, the safe area included: wholly out of the window.
        .offset(y: hidden ? -1.4 * travel : 0)
        .flickAnimation(Motion.panel, value: hidden)
        // The controller's bumpers step through the entries (`TabBar.tsx`).
        .onInput { action in
            guard case .tab(let delta) = action else { return false }
            // A dialog stays open: a bumper never closes it (`TvDialog`).
            guard router?.dialog == nil else { return true }
            if let next = FrameTabs.step(items: items, section: section, delta: delta) { go(next) }
            return true
        }
    }

    private func tab(id: String, label: String, icon: String?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(FrameTabStyle(label: label, icon: icon, active: active, pills: pills))
            .flickFocusable(activate: action)
            .focused(focus, equals: id)
            #if os(tvOS)
            // Never while the launch intro holds the remote's focus, nor over a pushed page.
            .prefersDefaultFocus(active && !introShowing && !pushed, in: scope)
            #endif
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

/// One entry: 44 pt high, its label (`px-5`) or its icon in a 44 pt square.
/// The active one sits on a soft pill, the focused one turns white; both
/// pills slide between entries (`tab-active`, `tab-focus`).
private struct FrameTabStyle: ButtonStyle {
    var label: String
    var icon: String?
    var active: Bool
    var pills: Namespace.ID

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            Group {
                if let icon {
                    Image(systemName: icon).font(.flick(size: 18, weight: .semibold))
                } else {
                    Text(label).font(.flick(size: 16, weight: .semibold)).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(focused ? Color.black : (active || hovering) ? .white : .white.opacity(0.6))
            .padding(.horizontal, icon == nil ? 20.ui : 0)
            .frame(width: icon == nil ? nil : 44.ui, height: 44.ui)
            .background {
                if active && !focused { Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "tab-active", in: pills) }
                if focused {
                    Capsule().fill(.white).shadow(color: .black.opacity(0.1), radius: 7.5, y: 10)
                        .matchedGeometryEffect(id: "tab-focus", in: pills)
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : focused ? 1.08 : 1)
            .flickAnimation(Motion.focus, value: focused)
            .flickAnimation(Motion.focus, value: configuration.isPressed)
            .flickAnimation(.easeOut(duration: 0.2), value: hovering)
        }
    }
}
