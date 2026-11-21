import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

private func account(_ server: String, kind: ProviderKind = .jellyfin, state: AccountState = .connected,
                     needsPassword: Bool = false, plexPin: Bool = false) -> ProfileAccount {
    ProfileAccount(kind: kind, serverName: server, userName: "ann", state: state,
                   baseURL: URL(string: "http://\(server.lowercased()).local/")!, needsPassword: needsPassword, plexPin: plexPin)
}

private func card(_ name: String, locked: Bool = false, hidden: Bool = false, accounts: [ProfileAccount] = [account("Home")]) -> ProfileCard {
    ProfileCard(id: ProfileID(), name: name, color: "#5e8bff", locked: locked, hidden: hidden, merged: false, accounts: accounts)
}

private func server(_ name: String) -> ServerDescriptor {
    FakeProvider.makeDescriptor(name: name)
}

private func manual(_ name: String, _ connections: [ServerDescriptor], pin: String? = nil) throws -> Profile {
    var p = Profile(name: name, color: Profiles.colors[0], origin: .manual, prefs: PersonalSettings())
    p.connections = connections.map(\.id)
    if let pin { p.pin = try PIN.hash(pin) }
    return p
}

/// An app over a temporary folder: these servers (answering with fake
/// providers), multi-user on in mode A with `profiles`, `resume` picked
/// again at startup.
@MainActor
private func app(servers: [ServerDescriptor], profiles: [Profile], resume: Profile) throws -> AppModel {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-profilesettings-\(UUID().uuidString)")
    let store = try Store(paths: Paths(root: root))
    try store.saveServers(servers)
    var config = ProfilesConfig()
    (config.enabled, config.mode, config.askOnStartup, config.profiles, config.lastProfile) = (true, .local, false, profiles, resume.id)
    try store.saveProfiles(config)
    let secrets = MemoryBackend()
    for d in servers { try Secrets.storeToken("token-\(d.name)", for: d.id, in: secrets) }
    return try AppModel(paths: Paths(root: root), secrets: secrets, makeProvider: { d, _, _ in FakeProvider(descriptor: d) })
}

/// A window on Settings › Profiles.
@MainActor
private func settingsWindow() -> Router {
    let router = Router()
    router.go(.settings(section: "profiles"))
    return router
}

/// Profile actions that answer as told and remember what they were asked.
@MainActor
private final class Stub {
    var state: ProfilesState
    var picked: [ProfileID?] = []
    var opened: [Route] = []
    var switches: [(ProfileID, String?)] = []
    var closed = 0

    init(_ cards: [ProfileCard], active: ProfileID? = nil, mode: ProfileMode = .serverUsers) {
        state = ProfilesState(enabled: true, mode: mode, askOnStartup: true, active: active, profiles: cards,
                              anyLocked: cards.contains(where: \.locked))
    }

    var actions: ProfileActions {
        var a = ProfileActions.inert(state: { self.state })
        a.checkPIN = { (_, pin) async throws(FlickError) in if pin != "1234" { throw .wrongPin } }
        a.switchProfile = { (id, pin) async throws(FlickError) -> SwitchOutcome in
            self.switches.append((id, pin))
            return SwitchOutcome(failed: [])
        }
        a.openPicker = { self.picked.append($0) }
        a.open = { self.opened.append($0) }
        return a
    }
}

@MainActor @Suite struct ProfilesSettingsTests {
    /// `ProfilesSettings.tsx`: off, only *Multiple users*; on, where profiles
    /// come from and *Ask at startup*, then the profiles ("(hidden)", "· you"),
    /// *Add Profile* in modes A/C, *Show / Hide Hidden Profiles* in mode B,
    /// *Choose Who's Watching…*.
    @Test func profileSectionRowsFollowTheMode() async throws {
        let ann = card("Ann"), ben = card("Ben", hidden: true), cat = card("Cat")
        let stub = Stub([ann, ben, cat], active: ann.id)
        let model = ProfilesSettingsModel(actions: stub.actions)

        stub.state.enabled = false
        #expect(model.settingRows == [.multipleUsers])
        #expect(model.profileRows.isEmpty)
        #expect(model.modeNote == nil)

        stub.state.enabled = true
        #expect(model.settingRows == [.multipleUsers, .mode, .askAtStartup])
        #expect(model.profileRows == [.profile(ann), .profile(cat), .showHidden(1), .chooseWhoIsWatching])
        #expect(model.label(ann) == "Ann · you")
        #expect(model.label(cat) == "Cat")
        #expect(model.modeNote == "Everyone who has an account on your servers gets a profile. The same name on several servers is one person.")
        #expect(model.rowTitle(.showHidden(1)) == "Show Hidden Profiles (1)")

        model.showHidden.toggle()
        #expect(model.profileRows == [.profile(ann), .profile(ben), .profile(cat), .hideHidden, .chooseWhoIsWatching])
        #expect(model.label(ben) == "Ben (hidden)")
        #expect(model.rowTitle(.hideHidden) == "Hide Hidden Profiles")

        stub.state.mode = .local
        model.showHidden = false
        #expect(model.profileRows == [.profile(ann), .profile(cat), .add, .chooseWhoIsWatching])
        #expect(model.modeNote == "Profiles made here. Each one signs in to its own servers.")
        stub.state.mode = .linked
        #expect(model.profileRows == [.profile(ann), .profile(cat), .add, .chooseWhoIsWatching])
        #expect(model.modeNote == "Profiles made here, each using some of the accounts already signed in.")

        model.chooseWhoIsWatching()
        #expect(stub.picked == [nil])
    }

    /// Turning multi-user off with a protected profile asks for a PIN (the
    /// "PIN Required" pad); a wrong one keeps asking, the right one goes
    /// through. A change that needs none (*Ask at startup*) never asks. The
    /// window stays on Settings, as the desktop does.
    @Test func aSensitiveChangeAsksForAPin() async throws {
        let a = server("A"), b = server("B")
        let ann = try manual("Ann", [a], pin: "1234"), ben = try manual("Ben", [b])
        let app = try app(servers: [a, b], profiles: [ann, ben], resume: ben)
        await app.start()
        #expect(app.profiles.activeID == ben.id)
        let router = settingsWindow()
        let model = ProfilesSettingsModel(actions: .live(app, keeping: router))

        #expect(await model.configure(enabled: true, mode: .local, askOnStartup: true) == .ok)
        #expect(!model.pinRequired, "Ask at startup needs no PIN")
        #expect(app.profiles.state.askOnStartup)

        #expect(await model.configure(enabled: false, mode: .local, askOnStartup: true) == .ok)
        #expect(model.pinRequired, "turning multi-user off asks for a PIN")
        #expect(app.profiles.state.enabled, "nothing changed yet")

        #expect(await model.submitPin("0000") == .wrong)
        #expect(model.pinRequired)
        #expect(app.profiles.state.enabled)

        let epoch = app.profileEpoch
        #expect(await model.submitPin("1234") == .ok)
        #expect(!model.pinRequired)
        #expect(!app.profiles.state.enabled)
        #expect(app.profileEpoch != epoch, "Ben's data left")
        #expect(app.keepsPlace(router), "the window that made the change stays on Settings")
        #expect(!app.keepsPlace(Router()), "every other window goes back to Home")
        #expect(!app.showsPicker, "multi-user off: nobody to pick")

        model.cancelPin()
        #expect(!model.pinRequired)
    }

    /// The quick switch: a Flick PIN is typed in place; a Plex PIN or a
    /// sign-in to make goes through the picker, opened on that profile.
    @Test func theSwitcherSendsPlexPinsAndSignInsToThePicker() async throws {
        let me = card("Me")
        let pia = card("Pia", accounts: [account("Cinema", kind: .plex, plexPin: true)])
        let sam = card("Sam", accounts: [account("Home", state: .pending, needsPassword: true)])
        let lou = card("Lou", locked: true)
        let ola = card("Ola")
        let gus = card("Gus", hidden: true)
        let stub = Stub([me, pia, sam, lou, ola, gus], active: me.id)
        let model = ProfileSwitcherModel(actions: stub.actions, close: { stub.closed += 1 })
        #expect(model.others.map(\.name) == ["Pia", "Sam", "Lou", "Ola"])

        model.pick(pia)
        model.pick(sam)
        #expect(stub.picked == [pia.id, sam.id])
        #expect(stub.closed == 2)
        #expect(stub.switches.isEmpty)

        model.pick(lou)
        #expect(model.pinFor == lou)
        #expect(stub.closed == 2, "the PIN is typed in the panel")
        #expect(await model.submitPIN("0000") == .wrong)
        #expect(stub.switches.isEmpty, "a wrong PIN never starts the switch")
        #expect(await model.submitPIN("1234") == .ok)
        await model.going?.value
        #expect(stub.switches.map(\.0) == [lou.id])
        #expect(stub.switches.map(\.1) == ["1234"])
        #expect(stub.closed == 3)

        model.pick(ola)
        await model.going?.value
        #expect(stub.switches.map(\.0) == [lou.id, ola.id])
        #expect(stub.switches.last?.1 == nil)
        #expect(stub.picked == [pia.id, sam.id], "nothing else went through the picker")

        // Both links leave the panel (on tvOS, its tab) before going on.
        model.manage()
        #expect(stub.closed == 5)
        #expect(stub.opened == [.settings(section: "profiles")])
        model.allProfiles()
        #expect(stub.closed == 6)
        #expect(stub.picked == [pia.id, sam.id, nil])
    }

    /// The sheet's Preferences opens the desktop's "Your Preferences"
    /// (`/settings?personal=1&s=playback`).
    @Test func preferencesOpenTheProfilesOwnSettings() {
        let me = card("Me")
        let stub = Stub([me], active: me.id, mode: .local)
        var closed = false
        let sheet = ProfileEditorModel(target: .card(me), actions: stub.actions, close: { closed = true })
        sheet.preferences()
        #expect(closed)
        #expect(stub.opened == [.settings(section: "playback", personal: true)])
    }

    /// Deleting a hand-made profile offers to remove the sign-ins nobody
    /// uses any more; the window stays on Settings, and once the question is
    /// answered someone has to be picked if the deleted profile was in use.
    @Test func deletingOffersToRemoveOrphanConnections() async throws {
        let a = server("A"), b = server("B")
        let ann = try manual("Ann", [a, b]), ben = try manual("Ben", [a]), cat = try manual("Cat", [a])
        let app = try app(servers: [a, b], profiles: [ann, ben, cat], resume: ann)
        await app.start()
        let router = settingsWindow()
        func editor(_ id: ProfileID, close: @escaping () -> Void) throws -> ProfileEditorModel {
            let card = try #require(app.profiles.state.profiles.first { $0.id == id })
            return ProfileEditorModel(target: .card(card), actions: .live(app, keeping: router), close: close)
        }

        // Cat's only sign-in is Ann's and Ben's too: nothing to offer.
        var closed = false
        let catSheet = try editor(cat.id) { closed = true }
        await catSheet.remove()
        #expect(closed)
        #expect(catSheet.stage == .form)
        #expect(app.registry.descriptors.count == 2)

        closed = false
        let annSheet = try editor(ann.id) { closed = true }
        await annSheet.remove()
        #expect(annSheet.stage == .orphans)
        #expect(annSheet.orphans == [b.id])
        #expect(annSheet.orphansNotice == ProfileEditorModel.orphansNotice(1, mac: true))
        #expect(ProfileEditorModel.orphansNotice(1, mac: true) == "One sign-in is no longer used by any profile. Remove it from this computer?")
        #expect(ProfileEditorModel.orphansNotice(1, mac: false) == "One sign-in is no longer used by any profile. Remove it from this device?",
                "\"this device\" off macOS (R-T13-2)")
        #expect(ProfileEditorModel.orphansNotice(2, mac: false) == "2 sign-ins are no longer used by any profile. Remove them from this device?")
        #expect(ProfileEditorModel.orphansNotice(2, mac: true) == "2 sign-ins are no longer used by any profile. Remove them from this computer?")
        #expect(!closed)
        #expect(app.profiles.activeID == nil)
        #expect(app.keepsPlace(router), "the sheet stays on screen to ask")
        #expect(!app.showsPicker, "not before the question is answered")

        await annSheet.removeOrphans()
        #expect(closed)
        #expect(app.registry.descriptors.map(\.id) == [a.id])
        #expect(app.showsPicker, "Ann was in use: someone has to be picked")
        #expect(app.pickerPick == nil)
    }

    /// The same delete from "Who's watching?" (a tile's Edit, the profile in
    /// use): the window under the picker starts over at Home, but the sheet,
    /// a dialog of that window, stays on screen to ask about the sign-ins.
    @Test func deletingTheActiveProfileFromThePickerKeepsItsQuestion() async throws {
        let a = server("A"), b = server("B")
        let ann = try manual("Ann", [a, b]), ben = try manual("Ben", [a])
        let app = try app(servers: [a, b], profiles: [ann, ben], resume: ann)
        await app.start()
        let router = Router()
        router.go(.search)
        app.openPicker()
        let card = try #require(app.profiles.state.profiles.first { $0.id == ann.id })
        var closed = false
        let sheet = ProfileEditorModel(target: .card(card), actions: .live(app, in: router), close: { closed = true })
        router.present(dialog: "editor")

        let epoch = app.profileEpoch
        await sheet.remove()
        #expect(app.profileEpoch != epoch, "Ann's data left")
        #expect(!app.keepsPlace(router), "the picker does not keep the window's place")
        app.follow(profileChangeIn: router)
        #expect(router.root == .home, "the window under the picker starts over")
        #expect(router.epoch == 1)
        #expect(router.dialog?.id == "editor", "the sheet stays on screen to ask")
        #expect(sheet.stage == .orphans)
        #expect(sheet.orphans == [b.id])
        #expect(!closed)

        await sheet.removeOrphans()
        #expect(closed)
        #expect(app.registry.descriptors.map(\.id) == [a.id])
        #expect(app.showsPicker)

        // Without the picker, a window that did not make the change loses its dialog with its pages.
        app.closePicker()
        let other = Router()
        other.present(dialog: "elsewhere")
        app.follow(profileChangeIn: other)
        #expect(other.dialog == nil)
    }
}
