import SwiftUI
import FlickCore
import FlickStorage

extension View {
    /// A profile's sheet over the window while `target` is set
    /// (`ProfileEditor.tsx` in its `TvDialog`).
    func profileEditor(_ target: Binding<ProfileEditorTarget?>, actions: ProfileActions) -> some View {
        modifier(ProfileEditorPresenter(target: target, actions: actions))
    }
}

private struct ProfileEditorPresenter: ViewModifier {
    @Binding var target: ProfileEditorTarget?
    var actions: ProfileActions

    func body(content: Content) -> some View {
        let title: String = switch target {
        case .card(let card)?: actions.state().profiles.first { $0.id == card.id }?.name ?? card.name
        default: L("New Profile")
        }
        content.flickDialog(isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), title: title) {
            if let target {
                // One sheet per person: opening another starts afresh.
                ProfileEditor(target: target, actions: actions) { self.target = nil }
                    .id(target.id)
            }
        }
    }
}

/// The sheet's content: unlock, the owner's PIN, "Merge with…", a new PIN,
/// the orphaned sign-ins, or the form.
struct ProfileEditor: View {
    @State private var model: ProfileEditorModel
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(target: ProfileEditorTarget, actions: ProfileActions, close: @escaping () -> Void) {
        _model = State(initialValue: ProfileEditorModel(target: target, actions: actions, close: close))
    }

    var body: some View {
        Group {
            switch model.stage {
            case .unlock:
                pad(L("Enter PIN"), hint: L("This profile is protected."), submit: model.submitUnlock, cancel: nil)
            case .ownerPin:
                pad(L("Enter PIN"), hint: L("This account belongs to a protected profile."), submit: model.submitOwnerPin,
                    cancel: model.cancelOwnerPin)
            case .merging:
                merging
            case .newPin:
                pad(L("Choose a PIN"), hint: L("4 digits."), submit: model.submitNewPin, cancel: model.cancelPIN)
            case .confirmPin:
                pad(L("Confirm the PIN"), hint: L("4 digits."), submit: model.submitNewPin, cancel: model.cancelPIN)
            case .orphans:
                orphans
            case .form:
                // Scrolls only when the window is too short for it (a phone).
                ViewThatFits(in: .vertical) {
                    form
                    ScrollView { form.padding(.vertical, 8) }.scrollIndicators(.hidden)
                }
            }
        }
        .animation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion), value: model.stage)
    }

    /// Each stage gets a pad of its own: a pad stays busy after `.ok`.
    private func pad(_ title: String, hint: String, submit: @escaping (String) async -> PinResult, cancel: (() -> Void)?) -> some View {
        PinPad(title: title, hint: hint, onSubmit: submit, onCancel: cancel)
            .frame(maxWidth: .infinity)
            .id(model.stage)
    }

    // MARK: Merging

    private var merging: some View {
        VStack(alignment: .leading, spacing: 16) {
            Notice {
                Text(L("Choose the profile that \(model.card?.name ?? "") is also. Their accounts are joined under that profile; you can undo it from its sheet."))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.mergeTargets, id: \.id) { other in
                    FlickButton(other.name) { Task { await model.pickMergeTarget(other) } }
                }
            }
            FlickButton(L("Cancel"), variant: .ghost) { model.merging = false }
        }
    }

    // MARK: Orphans

    private var orphans: some View {
        VStack(alignment: .leading, spacing: 16) {
            Notice { Text(model.orphansNotice) }
            HStack(spacing: 12) {
                FlickButton(L("Remove"), variant: .danger) { Task { await model.removeOrphans() } }
                FlickButton(L("Keep")) { model.finishDelete() }
            }
        }
    }

    // MARK: Form

    private var form: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 20) {
                ProfileAvatar(card: model.preview, size: 80)
                FlickTextField(L("Name"), text: $model.name, autofocus: model.card == nil)
            }
            FlowLayout(spacing: 12, lineSpacing: 12) {
                ForEach(Profiles.colors, id: \.self) { c in
                    Swatch(color: c, selected: c == model.color) { model.color = c }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Colour"))
            if model.showsPicture {
                Segmented([Choice(AvatarStyle.server, L("From server")), Choice(.initials, L("Initials"))],
                          selection: Binding(get: { model.avatar }, set: { model.setAvatar($0) }), label: L("Picture"))
            }
            if let card = model.card { accounts(card) }
            buttons
        }
    }

    private func accounts(_ card: ProfileCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Accounts")).font(.flick(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                .accessibilityAddTraits(.isHeader)
            if model.mode == .linked {
                // Every connection on this device, for linking only (R-C3-2):
                // one another protected profile uses asks its PIN on save.
                ForEach(model.connections, id: \.server.id) { entry in
                    AccountRow(kind: entry.server.kind, text: "\(entry.server.user.name) · \(entry.server.name)") {
                        FlickSwitch(isOn: Binding(get: { model.links.contains(entry.server.id) }, set: { model.setLink(entry.server.id, $0) }),
                                    label: L("Use \(entry.server.name) as \(entry.server.user.name)"))
                    }
                }
            } else {
                ForEach(Array(card.accounts.enumerated()), id: \.offset) { _, account in
                    AccountRow(kind: account.kind, text: "\(account.userName) · \(account.serverName)", note: Self.note(account.state)) {
                        if model.derived, let connection = account.connection, card.accounts.count > 1 {
                            FlickButton(L("Detach"), variant: .ghost, size: .sm) { Task { await model.detach(connection) } }
                        }
                    }
                }
            }
            if model.mode == .local {
                if model.isActive {
                    FlickButton(L("Add a Server"), size: .sm) { model.addServer() }
                } else {
                    Text(L("Switch to this profile to add its servers.")).font(.flick(size: 14)).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
    }

    private static func note(_ state: AccountState) -> String? {
        switch state {
        case .connected: nil
        case .pending: L("sign-in needed")
        case .disabled: L("off")
        case .offline: L("offline")
        }
    }

    private var buttons: some View {
        let card = model.card
        return FlowLayout(spacing: 12, lineSpacing: 12) {
            FlickButton(card == nil ? L("Create") : L("Save"), variant: .primary) { Task { await model.save() } }
                .disabled(!model.canSave)
            if let card {
                FlickButton(card.locked ? L("Change PIN") : L("Set PIN")) { model.startPIN() }
                if card.locked { FlickButton(L("Remove PIN")) { Task { await model.removePin() } } }
                if model.isActive { FlickButton(L("Preferences"), variant: .ghost) { model.preferences() } }
                if model.derived, model.state.profiles.count > 1 { FlickButton(L("Merge with…")) { model.merging = true } }
                if card.merged { FlickButton(L("Undo merge")) { Task { await model.unmerge() } } }
                if model.derived {
                    FlickButton(card.hidden ? L("Show") : L("Hide"), variant: .ghost) { Task { await model.setHidden(!card.hidden) } }
                } else {
                    FlickButton(L("Delete"), variant: .danger) { Task { await model.remove() } }
                }
            }
        }
        .padding(.top, 8)
    }
}

/// One account of the sheet: where it comes from, then its control.
private struct AccountRow<Trailing: View>: View {
    var kind: ProviderKind
    var text: String
    var note: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            ProviderLogo(kind: kind)
            HStack(spacing: 0) {
                Text(verbatim: text).lineLimit(1).truncationMode(.tail)
                if let note { Text(verbatim: " · \(note)").lineLimit(1).foregroundStyle(.white.opacity(0.5)).layoutPriority(1) }
            }
            .font(.flick(size: 15))
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.05)))
        // Its control sits at the far right: down from the buttons on the left still reaches it.
        .tvFocusSection()
    }
}

/// One profile colour: a ring when chosen or focused, a check when chosen.
private struct Swatch: View {
    var color: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            FlickInteractive { active in
                ZStack {
                    Circle().fill(ProfileHelpers.gradientStops(for: color)[1].color)
                    if selected {
                        Image(systemName: "checkmark").font(.flick(size: 16, weight: .bold)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                    }
                }
                .frame(width: 40.ui, height: 40.ui)
                // `ring-2 ring-white ring-offset-2`; focus draws it bolder than the chosen colour's.
                .overlay { Circle().strokeBorder(.white, lineWidth: active ? 3.ui : 2).padding(-4).opacity(active ? 1 : selected ? 0.5 : 0) }
                .scaleEffect(active ? 1.15 : 1)
                .flickAnimation(Motion.focus, value: active)
            }
        }
        .buttonStyle(FlickPressStyle())
        .flickFocusable(activate: action)
        .accessibilityLabel(L("Colour \(color)"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
