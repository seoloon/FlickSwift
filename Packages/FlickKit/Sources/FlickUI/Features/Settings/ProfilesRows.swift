import SwiftUI
import Observation
import FlickCore

/// Settings › Profiles (`ProfilesSettings.tsx`): turn multi-user on,
/// choose where profiles come from, list and edit them. Changes that could
/// get past a PIN ask for one. No view here.
@MainActor @Observable
final class ProfilesSettingsModel {
    enum SettingRow: Hashable {
        case multipleUsers, mode, askAtStartup
    }

    enum ProfileRow: Hashable {
        case profile(ProfileCard)
        case add
        /// Mode B, with this many hidden.
        case showHidden(Int)
        case hideHidden
        case chooseWhoIsWatching
    }

    /// A configuration refused for want of a PIN, sent again with the one typed.
    private struct Change: Equatable {
        var enabled: Bool
        var mode: ProfileMode
        var askOnStartup: Bool
    }

    static var modes: [Choice<ProfileMode>] {
        [Choice(.serverUsers, L("Server users")), Choice(.local, L("Flick profiles")), Choice(.linked, L("Linked profiles"))]
    }

    static func note(_ mode: ProfileMode) -> String {
        switch mode {
        case .serverUsers: L("Everyone who has an account on your servers gets a profile. The same name on several servers is one person.")
        case .local: L("Profiles made here. Each one signs in to its own servers.")
        case .linked: L("Profiles made here, each using some of the accounts already signed in.")
        }
    }

    var showHidden = false
    /// The profile sheet open, if any.
    var editing: ProfileEditorTarget?
    private var pending: Change?
    @ObservationIgnored let actions: ProfileActions

    init(actions: ProfileActions) {
        self.actions = actions
    }

    var state: ProfilesState { actions.state() }

    /// "PIN Required" is on screen.
    var pinRequired: Bool { pending != nil }

    var settingRows: [SettingRow] { state.enabled ? [.multipleUsers, .mode, .askAtStartup] : [.multipleUsers] }

    var modeNote: String? { state.enabled ? Self.note(state.mode) : nil }

    /// The "Profiles" group (multi-user on).
    var profileRows: [ProfileRow] {
        let state = state
        guard state.enabled else { return [] }
        let hidden = state.profiles.filter(\.hidden).count
        var rows = state.profiles.filter { showHidden || !$0.hidden }.map(ProfileRow.profile)
        if state.mode != .serverUsers { rows.append(.add) }
        if state.mode == .serverUsers, hidden > 0 { rows.append(showHidden ? .hideHidden : .showHidden(hidden)) }
        rows.append(.chooseWhoIsWatching)
        return rows
    }

    func label(_ card: ProfileCard) -> String {
        var label = card.name
        if card.hidden { label += L(" (hidden)") }
        if card.id == state.active { label += L(" · you") }
        return label
    }

    func rowTitle(_ row: ProfileRow) -> String {
        switch row {
        case .profile(let card): label(card)
        case .add: L("Add Profile")
        case .showHidden(let count): L("Show Hidden Profiles (\(count))")
        case .hideHidden: L("Hide Hidden Profiles")
        case .chooseWhoIsWatching: L("Choose Who’s Watching…")
        }
    }

    func select(_ row: ProfileRow) {
        switch row {
        case .profile(let card): editing = .card(card)
        case .add: editing = .new
        case .showHidden, .hideHidden: showHidden.toggle()
        case .chooseWhoIsWatching: chooseWhoIsWatching()
        }
    }

    func chooseWhoIsWatching() {
        actions.openPicker(nil)
    }

    // MARK: Configuring

    /// Sends the change. Refused for want of a PIN and none typed yet: "PIN
    /// Required" asks for one (`ok` either way, the pad shows the rest). On,
    /// but nobody holds what was loaded: someone has to be picked.
    func configure(enabled: Bool, mode: ProfileMode, askOnStartup: Bool, pin: String? = nil) async -> PinResult {
        do {
            try await actions.configure(enabled, mode, askOnStartup, pin)
        } catch {
            switch ProfileHelpers.pinError(error) {
            case .wrong?:
                if pin == nil { pending = Change(enabled: enabled, mode: mode, askOnStartup: askOnStartup) }
                return pin == nil ? .ok : .wrong
            case .locked(let seconds)?:
                if pin == nil { pending = Change(enabled: enabled, mode: mode, askOnStartup: askOnStartup) }
                return pin == nil ? .ok : .locked(seconds)
            case nil:
                actions.fail(errorText(error))
                return .ok
            }
        }
        let state = state
        if state.enabled, state.active == nil { actions.openPicker(nil) }
        return .ok
    }

    /// The PIN typed in "PIN Required" for the change waiting on it.
    func submitPin(_ pin: String) async -> PinResult {
        guard let change = pending else { return .wrong }
        let result = await configure(enabled: change.enabled, mode: change.mode, askOnStartup: change.askOnStartup, pin: pin)
        if result == .ok { pending = nil }
        return result
    }

    func cancelPin() {
        pending = nil
    }
}

/// The section's rows, word for word from `ProfilesSettings.tsx`.
struct ProfilesRows: View {
    @State private var model: ProfilesSettingsModel

    init(actions: ProfileActions) {
        _model = State(initialValue: ProfilesSettingsModel(actions: actions))
    }

    var body: some View {
        @Bindable var model = model
        let state = model.state
        VStack(alignment: .leading, spacing: 32) {
            SettingsGroup {
                ForEach(model.settingRows, id: \.self) { row in
                    switch row {
                    case .multipleUsers:
                        ToggleRow(L("Multiple users"), hint: L("Choose who is watching. Each person keeps their own history, favourites and preferences."),
                                  isOn: binding(state.enabled) { [model] v in
                                      await model.configure(enabled: v, mode: state.mode, askOnStartup: state.askOnStartup)
                                  })
                    case .mode:
                        SelectRow(L("Profiles come from"), selection: binding(state.mode) { [model] m in
                            await model.configure(enabled: true, mode: m, askOnStartup: state.askOnStartup)
                        }, options: ProfilesSettingsModel.modes)
                    case .askAtStartup:
                        ToggleRow(L("Ask at startup"), hint: L("Show “Who’s watching?” each time Flick opens."),
                                  isOn: binding(state.askOnStartup) { [model] v in
                                      await model.configure(enabled: true, mode: state.mode, askOnStartup: v)
                                  })
                    }
                }
            } note: {
                if let note = model.modeNote { Text(note) }
            }
            if state.enabled {
                SettingsGroup(L("Profiles")) {
                    ForEach(model.profileRows, id: \.self) { row in
                        if case .profile(let card) = row {
                            LinkViewRow(model.rowTitle(row), action: { model.select(row) }) {
                                AccountPills(accounts: card.accounts, alignment: .trailing)
                            }
                        } else {
                            LinkRow(model.rowTitle(row)) { model.select(row) }
                        }
                    }
                }
            }
        }
        .profileEditor($model.editing, actions: model.actions)
        .flickDialog(isPresented: Binding(get: { model.pinRequired }, set: { if !$0 { model.cancelPin() } }), title: L("PIN Required")) {
            PinPad(title: L("Enter a profile PIN"), hint: L("This change needs the PIN of a protected profile."),
                   onSubmit: { await model.submitPin($0) }, onCancel: { model.cancelPin() })
                .frame(maxWidth: .infinity)
        }
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.arguments.contains("-FlickDemoEditor") { model.editing = .card(ProfilesDemo.cards[1]) }
        }
        #endif
    }

    /// Shows `value`; a change is sent (the row follows the state it leads to).
    private func binding<T>(_ value: T, _ send: @escaping @MainActor (T) async -> PinResult) -> Binding<T> {
        Binding(get: { value }, set: { next in Task { _ = await send(next) } })
    }
}
