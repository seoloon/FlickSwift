import Foundation
import Observation
import FlickCore
import FlickStorage
import FlickCatalog

/// Whose sheet is open: a new profile, or one of the list.
enum ProfileEditorTarget: Hashable, Sendable {
    case new
    case card(ProfileCard)

    /// The same person's sheet stays the same sheet while their card changes.
    var id: String {
        switch self {
        case .new: "new"
        case .card(let card): "\(card.id)"
        }
    }
}

/// A profile's sheet (`ProfileEditor.tsx`): name, colour, picture, PIN,
/// accounts, delete / hide, merges. A protected profile is unlocked with
/// its PIN first; that PIN then authorises every change in the sheet (the
/// service checks it again). Linking an account another protected profile
/// uses asks for that profile's PIN. No view here.
@MainActor @Observable
final class ProfileEditorModel {
    /// What the sheet shows, in the desktop's order of precedence.
    enum Stage: Equatable {
        case unlock, ownerPin, merging, newPin, confirmPin, orphans, form
    }

    private enum PinStep: Equatable {
        case new
        case confirm(String)
    }

    let target: ProfileEditorTarget
    var name: String
    var color: String
    /// Only a changed picture is sent: a missing one must not flip to Initials.
    private(set) var avatar: AvatarStyle
    private(set) var avatarTouched = false
    /// Mode C: the connections this profile uses.
    private(set) var links: [ServerID]
    /// The profile's PIN, once typed: it authorises the sheet's changes.
    private(set) var unlock: String?
    /// "Merge with…": choosing the other profile.
    var merging = false
    /// Sign-ins nobody uses after a delete: the sheet offers to remove them.
    private(set) var orphans: [ServerID] = []

    /// A new profile already created, so a retried save never creates it twice.
    @ObservationIgnored private var created: ProfileID?
    /// A change refused for an owner's PIN, sent again with the one typed.
    private var ownerRetry: (@MainActor (String) async -> PinResult)?
    private var pinStep: PinStep?
    /// The deleted profile was in use: someone is picked once the orphans are answered.
    @ObservationIgnored private var leaveAfter = false
    /// The picture's id while the profile does not exist yet.
    @ObservationIgnored private let previewID = ProfileID()
    @ObservationIgnored private let actions: ProfileActions
    @ObservationIgnored private let close: () -> Void

    init(target: ProfileEditorTarget, actions: ProfileActions, close: @escaping () -> Void) {
        self.target = target
        self.actions = actions
        self.close = close
        switch target {
        case .card(let card):
            name = card.name
            color = card.color
            avatar = card.avatarKey == nil ? .initials : .server
            links = card.accounts.compactMap(\.connection)
        case .new:
            name = ""
            color = Profiles.colors[actions.state().profiles.count % Profiles.colors.count]
            avatar = .server
            links = []
        }
    }

    // MARK: What shows

    var state: ProfilesState { actions.state() }

    /// The profile as it is now (a PIN set, a picture changed), else as opened.
    var card: ProfileCard? {
        guard case .card(let opened) = target else { return nil }
        return state.profiles.first { $0.id == opened.id } ?? opened
    }

    var mode: ProfileMode { state.mode }
    /// Mode B: profiles made from server users.
    var derived: Bool { mode == .serverUsers }
    var locked: Bool { card?.locked == true && unlock == nil }
    var isActive: Bool { card.map { $0.id == state.active } ?? false }
    var title: String { card?.name ?? L("New Profile") }
    var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var stage: Stage {
        if locked { return .unlock }
        if ownerRetry != nil { return .ownerPin }
        if merging, card != nil { return .merging }
        if let pinStep { return pinStep == .new ? .newPin : .confirmPin }
        if !orphans.isEmpty { return .orphans }
        return .form
    }

    /// The avatar as it would look with the name, colour and picture chosen.
    var preview: ProfileCard {
        ProfileCard(id: card?.id ?? previewID, name: name.isEmpty ? "?" : name, color: color,
                    avatarKey: avatar == .server ? card?.avatarKey : nil, locked: false, hidden: false, merged: false, accounts: [])
    }

    /// "From server" / "Initials" only means something with an account.
    var showsPicture: Bool { !(card?.accounts.isEmpty ?? true) }

    /// Mode C: every connection on this device, to link (`allServersQuery`).
    var connections: [ServerEntry] { actions.connections() }

    /// Everyone else, for "Merge with…".
    var mergeTargets: [ProfileCard] {
        guard let card else { return [] }
        return state.profiles.filter { $0.id != card.id }
    }

    var orphansNotice: String {
        #if os(macOS)
        Self.orphansNotice(orphans.count, mac: true)
        #else
        Self.orphansNotice(orphans.count, mac: false)
        #endif
    }

    /// "this device" off macOS (R-T13-2).
    static func orphansNotice(_ count: Int, mac: Bool) -> String {
        switch (count == 1, mac) {
        case (true, true): L("One sign-in is no longer used by any profile. Remove it from this computer?")
        case (true, false): L("One sign-in is no longer used by any profile. Remove it from this device?")
        case (false, true): L("\(count) sign-ins are no longer used by any profile. Remove them from this computer?")
        case (false, false): L("\(count) sign-ins are no longer used by any profile. Remove them from this device?")
        }
    }

    // MARK: Editing

    func setAvatar(_ style: AvatarStyle) {
        avatar = style
        avatarTouched = true
    }

    func setLink(_ id: ServerID, _ on: Bool) {
        if on {
            if !links.contains(id) { links.append(id) }
        } else {
            links.removeAll { $0 == id }
        }
    }

    /// Saves `edit`; a PIN refusal (the profile itself is unlocked) means an
    /// account belongs to a protected profile: its PIN is asked, then the
    /// edit is sent again.
    private func update(_ id: ProfileID, _ edit: ProfileEdit, ownerPin: String? = nil) async -> PinResult {
        do {
            try await actions.update(id, edit, unlock, ownerPin)
        } catch {
            let refused = ProfileHelpers.pinError(error)
            if refused != nil, ownerPin == nil {
                ownerRetry = { [weak self] typed in await self?.update(id, edit, ownerPin: typed) ?? .wrong }
                return .ok
            }
            if let refused { return PinResult(refused) }
            ownerRetry = nil
            actions.fail(errorText(error))
            return .ok
        }
        ownerRetry = nil
        close()
        return .ok
    }

    func save() async {
        do throws(FlickError) {
            guard let card else {
                let id: ProfileID
                if let created { id = created } else { id = try await actions.create(name, color) }
                created = id
                if mode == .linked, !links.isEmpty {
                    _ = await update(id, ProfileEdit(connections: links))
                } else {
                    close()
                }
                return
            }
            _ = await update(card.id, ProfileEdit(name: name, color: color, avatar: avatarTouched ? avatar : nil,
                                                  connections: mode == .linked ? links : nil))
        } catch {
            actions.fail(errorText(error))
        }
    }

    /// The owner's PIN for the change waiting on it.
    func submitOwnerPin(_ pin: String) async -> PinResult {
        await ownerRetry?(pin) ?? .wrong
    }

    func cancelOwnerPin() {
        ownerRetry = nil
    }

    func setHidden(_ hidden: Bool) async {
        guard let card else { return }
        do {
            try await actions.update(card.id, ProfileEdit(hidden: hidden), unlock, nil)
            close()
        } catch {
            actions.fail(errorText(error))
        }
    }

    // MARK: Deleting

    func remove() async {
        guard let card else { return }
        let wasActive = isActive
        do {
            let left = try await actions.delete(card.id, unlock)
            if left.isEmpty {
                close()
                if wasActive { actions.openPicker(nil) }
            } else {
                leaveAfter = wasActive
                orphans = left
            }
        } catch {
            actions.fail(errorText(error))
        }
    }

    func removeOrphans() async {
        do {
            try await actions.removeConnections(orphans)
            finishDelete()
        } catch {
            actions.fail(errorText(error))
        }
    }

    func finishDelete() {
        close()
        if leaveAfter { actions.openPicker(nil) }
    }

    // MARK: Accounts (mode B)

    func detach(_ connection: ServerID) async {
        guard let card else { return }
        do {
            try await actions.detach(card.id, connection, unlock)
            close()
        } catch {
            actions.fail(errorText(error))
        }
    }

    /// Folds this profile into `into` (same person under another name).
    private func merge(into: ProfileCard, intoPin: String? = nil) async -> PinResult {
        guard let card else { return .wrong }
        do {
            try await actions.merge(card.id, into.id, unlock, intoPin)
        } catch {
            if let refused = ProfileHelpers.pinError(error) { return PinResult(refused) }
            actions.fail(errorText(error))
            return .ok
        }
        ownerRetry = nil
        actions.show(L("\(card.name) merged into \(into.name)"))
        close()
        return .ok
    }

    func pickMergeTarget(_ into: ProfileCard) async {
        guard into.locked else {
            _ = await merge(into: into)
            return
        }
        merging = false
        ownerRetry = { [weak self] typed in await self?.merge(into: into, intoPin: typed) ?? .wrong }
    }

    func unmerge() async {
        guard let card else { return }
        do {
            try await actions.unmerge(card.id, unlock)
            actions.show(L("Merge undone"))
            close()
        } catch {
            actions.fail(errorText(error))
        }
    }

    // MARK: PIN

    func submitUnlock(_ pin: String) async -> PinResult {
        guard let card else { return .wrong }
        do {
            try await actions.checkPIN(card.id, pin)
            unlock = pin
            return .ok
        } catch {
            return ProfileHelpers.pinError(error).map(PinResult.init) ?? .wrong
        }
    }

    func startPIN() {
        pinStep = .new
    }

    func cancelPIN() {
        pinStep = nil
    }

    /// Typed twice; a mismatch starts over.
    func submitNewPin(_ pin: String) async -> PinResult {
        guard let card, let step = pinStep else { return .wrong }
        guard case .confirm(let first) = step else {
            pinStep = .confirm(pin)
            return .ok
        }
        guard pin == first else {
            pinStep = .new
            return .wrong
        }
        do {
            try await actions.setPIN(card.id, unlock, pin)
            unlock = pin
            pinStep = nil
            actions.show(L("PIN set"))
            return .ok
        } catch {
            return ProfileHelpers.pinError(error).map(PinResult.init) ?? .wrong
        }
    }

    func removePin() async {
        guard let card else { return }
        do {
            try await actions.setPIN(card.id, unlock, nil)
            actions.show(L("PIN removed"))
            close()
        } catch {
            actions.fail(errorText(error))
        }
    }

    // MARK: Elsewhere

    /// Mode A, the profile in use: its servers are added from Servers.
    func addServer() {
        close()
        actions.open(.settings(section: SettingsSection.servers.rawValue))
    }

    /// The profile in use's own settings: "Your Preferences" (the desktop's
    /// `/settings?personal=1&s=playback`), opened on Playback.
    func preferences() {
        close()
        actions.open(.settings(section: SettingsSection.playback.rawValue, personal: true))
    }
}
