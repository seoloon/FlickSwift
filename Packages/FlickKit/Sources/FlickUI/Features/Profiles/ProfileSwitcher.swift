import SwiftUI
import Observation
import FlickCore

/// The quick switch (`ProfileSwitcher.tsx`): the other people, on a glass
/// panel opened from the active profile. A Flick PIN is typed in place;
/// anything else to type (a Plex PIN, sign-ins) goes through the picker.
/// No view here.
@MainActor @Observable
final class ProfileSwitcherModel {
    /// The protected profile whose PIN is being typed.
    private(set) var pinFor: ProfileCard?
    /// The switch in flight, if any (tests wait on it).
    @ObservationIgnored private(set) var going: Task<Void, Never>?
    @ObservationIgnored private let actions: ProfileActions
    @ObservationIgnored private let close: () -> Void

    init(actions: ProfileActions, close: @escaping () -> Void) {
        self.actions = actions
        self.close = close
    }

    var others: [ProfileCard] {
        let state = actions.state()
        return ProfileHelpers.visibleProfiles(state.profiles).filter { $0.id != state.active }
    }

    func pick(_ card: ProfileCard) {
        guard !actions.isSwitching() else { return }
        if ProfileHelpers.needsPlexPin(card) || !ProfileHelpers.pendingSignIns(card).isEmpty {
            close()
            actions.openPicker(card.id)
        } else if card.locked {
            pinFor = card
        } else {
            go(card, pin: nil)
        }
    }

    /// Checked before the switch: a wrong PIN never stops playback.
    func submitPIN(_ pin: String) async -> PinResult {
        guard let card = pinFor else { return .wrong }
        do {
            try await actions.checkPIN(card.id, pin)
        } catch {
            return ProfileHelpers.pinError(error).map(PinResult.init) ?? .wrong
        }
        go(card, pin: pin)
        return .ok
    }

    func cancelPIN() {
        pinFor = nil
    }

    private func go(_ card: ProfileCard, pin: String?) {
        close()
        let actions = actions
        going = Task {
            do {
                let outcome = try await actions.switchProfile(card.id, pin)
                if !outcome.failed.isEmpty { actions.show(L("\(outcome.failed.joined(separator: ", ")) did not answer")) }
            } catch {
                actions.fail(errorText(error))
            }
        }
    }

    /// "All Profiles…": the picker.
    func allProfiles() {
        close()
        actions.openPicker(nil)
    }

    /// "Manage Profiles": Settings › Profiles.
    func manage() {
        close()
        actions.open(.settings(section: SettingsSection.profiles.rawValue))
    }
}

// MARK: The panel

/// The glass panel: the other people, then *All Profiles…* and *Manage
/// Profiles*; a protected person's PIN pad in its place.
struct ProfileSwitcherPanel: View {
    @State private var model: ProfileSwitcherModel
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(actions: ProfileActions, close: @escaping () -> Void) {
        _model = State(initialValue: ProfileSwitcherModel(actions: actions, close: close))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let card = model.pinFor {
                PinPad(title: L("Enter \(card.name)’s PIN"), onSubmit: { await model.submitPIN($0) }, onCancel: { model.cancelPIN() })
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .transition(.opacity)
            } else {
                let others = model.others
                ForEach(others, id: \.id) { card in
                    SwitcherRow(action: { model.pick(card) }) {
                        ProfileAvatar(card: card, size: 40.ui)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(card.name).font(.flick(size: 15, weight: .semibold)).lineLimit(1)
                                if card.locked { Image(systemName: "lock.fill").font(.flick(size: 11)).opacity(0.6) }
                            }
                            AccountPills(accounts: card.accounts, alignment: .leading)
                        }
                    }
                    .accessibilityLabel(card.locked ? L("\(card.name), PIN protected") : card.name)
                }
                if !others.isEmpty {
                    Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6)
                }
                SwitcherRow(action: { model.allProfiles() }) {
                    Image(systemName: "person.2").font(.flick(size: 18))
                } label: {
                    Text(L("All Profiles…"))
                }
                SwitcherRow(action: { model.manage() }) {
                    Image(systemName: "slider.horizontal.2.square").font(.flick(size: 18))
                } label: {
                    Text(L("Manage Profiles"))
                }
            }
        }
        .animation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion), value: model.pinFor)
        .foregroundStyle(.white)
        #if DEBUG
        // `-FlickDemoManage`: Manage Profiles is chosen after a while (captures).
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-FlickDemoManage") else { return }
            try? await Task.sleep(for: .seconds(4))
            model.manage()
        }
        #endif
    }
}

/// One line of the panel: a 40 pt icon slot, then its label. 28 pt panel,
/// 8 pt padding: rows use 20 pt so the corners stay concentric.
private struct SwitcherRow<Icon: View, Label: View>: View {
    var action: () -> Void
    @ViewBuilder var icon: Icon
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) {
            FlickFocusHover { focused, hovering in
                HStack(spacing: 12) {
                    icon.frame(width: 40.ui)
                    label.frame(maxWidth: .infinity, alignment: .leading)
                }
                .environment(\.onLightBackground, focused)
                .font(.flick(size: 15))
                .foregroundStyle(focused ? Color.black : .white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 48.ui)
                .background {
                    RoundedRectangle(cornerRadius: 20.ui, style: .continuous)
                        .fill(.white.opacity(focused ? 1 : hovering ? 0.08 : 0))
                }
                .contentShape(Rectangle())
                .flickAnimation(Motion.focus, value: focused)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.98))
        .flickFocusable(activate: action)
    }
}

// MARK: Where it opens

/// Where the active profile's button sits, for the panel to open beside it.
struct ProfileSwitcherAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension Router {
    /// The quick switch is a dialog of the window: Back (Escape, Menu)
    /// closes it, and going anywhere does too.
    static let switcherID = "profile-switcher"

    var showsSwitcher: Bool { dialog?.id == Self.switcherID }

    func openSwitcher() {
        present(dialog: Self.switcherID)
    }

    func closeSwitcher() {
        dismissDialog(Self.switcherID)
    }
}

/// Draws the panel over the shell, beside the active profile's button:
/// under it in the sidebar (`.below`), above it on a bottom tab bar (`.above`).
struct ProfileSwitcherHost: ViewModifier {
    enum Opening { case below, above }
    var opening: Opening

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.focusLayer) private var layer

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ProfileSwitcherAnchor.self) { anchor in
            GeometryReader { proxy in
                ZStack(alignment: opening == .below ? .topLeading : .bottomTrailing) {
                    if router.showsSwitcher, let anchor {
                        let rect = proxy[anchor]
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { router.closeSwitcher() }
                            .accessibilityHidden(true)
                        ProfileSwitcherPanel(actions: .of(app, window: router), close: { router.closeSwitcher() })
                            // A layer of its own: the spatial focus stays in the panel.
                            .environment(\.focusLayer, layer + 1)
                            .padding(8)
                            .frame(width: min(336.ui, proxy.size.width - 32))
                            .flickGlass(.strong, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                            .padding(opening == .below ? .leading : .trailing, opening == .below ? rect.minX : proxy.size.width - rect.maxX)
                            // Clear of the tab bar's glass (its 5 pt padding) above the avatar.
                            .padding(opening == .below ? .top : .bottom, opening == .below ? rect.maxY + 8 : proxy.size.height - rect.minY + 16)
                            .transition(.scale(scale: 0.92, anchor: opening == .below ? .topLeading : .bottomTrailing).combined(with: .opacity))
                            .accessibilityAddTraits(.isModal)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: opening == .below ? .topLeading : .bottomTrailing)
                .animation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion), value: router.showsSwitcher)
            }
        }
    }
}

// MARK: The active profile's button

/// The active profile in the sidebar's header (`SidebarProfile`): avatar,
/// name, ⇅. Collapsed, only the avatar shows. Nothing without a profile.
struct SidebarProfile: View {
    var collapsed: Bool
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        if let card = ProfileHelpers.activeCard(ProfileActions.of(app, window: router).state()) {
            Button { router.openSwitcher() } label: { EmptyView() }
                .buttonStyle(SidebarProfileStyle(card: card, collapsed: collapsed, flies: !app.showsPicker))
                .flickFocusable { router.openSwitcher() }
                .anchorPreference(key: ProfileSwitcherAnchor.self, value: .bounds) { $0 }
                .help(collapsed ? card.name : "")
                .accessibilityLabel(L("Profile: \(card.name). Switch profile"))
                .padding(.bottom, 12)
        }
    }
}

private struct SidebarProfileStyle: ButtonStyle {
    var card: ProfileCard
    var collapsed: Bool
    var flies: Bool

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            ProfileAvatar(card: card, size: 28)
                .profileAvatarFlight(card.id, enabled: flies)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
                // The name never takes part in layout: collapsed, the avatar stays put.
                .overlay(alignment: .leading) {
                    HStack(spacing: 8) {
                        Text(card.name).font(.flick(size: 15, weight: .medium)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.up.chevron.down").font(.flick(size: 12, weight: .semibold)).opacity(0.5)
                    }
                    .padding(.leading, 8 + 28 + 12)
                    .padding(.trailing, 8)
                    .opacity(collapsed ? 0 : 1)
                    .animation(collapsed ? .easeOut(duration: 0.15) : .easeOut(duration: 0.3).delay(0.2), value: collapsed)
                }
                .foregroundStyle(focused ? Color.black : .white)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(focused ? 1 : hovering ? 0.07 : 0))
                }
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.04 : 1)
                .flickAnimation(Motion.focus, value: focused)
        }
    }
}

/// The active profile at the end of a tab bar (`TabBarProfile`, D4): the
/// phone's at the bottom, Flick Frame's at the top (sizes at its scale).
struct TabBarProfile: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        if let card = ProfileHelpers.activeCard(ProfileActions.of(app, window: router).state()) {
            Button { router.openSwitcher() } label: {
                FlickInteractive { active in
                    ProfileAvatar(card: card, size: 36.ui)
                        .profileAvatarFlight(card.id, enabled: !app.showsPicker)
                        .frame(width: 44.ui, height: 44.ui)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 2).opacity(active ? 1 : 0) }
                        .scaleEffect(active ? 1.12 : 1)
                        .flickAnimation(Motion.focus, value: active)
                }
            }
            .buttonStyle(FlickPressStyle())
            .flickFocusable { router.openSwitcher() }
            .anchorPreference(key: ProfileSwitcherAnchor.self, value: .bounds) { $0 }
            .padding(.leading, 4.ui)
            .accessibilityLabel(L("Profile: \(card.name). Switch profile"))
        }
    }
}
