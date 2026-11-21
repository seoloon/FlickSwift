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

private func card(_ name: String, locked: Bool = false, accounts: [ProfileAccount] = [account("Home")]) -> ProfileCard {
    ProfileCard(id: ProfileID(), name: name, color: "#5e8bff", locked: locked, hidden: false, merged: false, accounts: accounts)
}

/// Services that answer as told and remember what they were asked.
@MainActor
private final class Stub {
    var state: ProfilesState
    var pin = "1234"
    var switchError: FlickError?
    var switches: [(ProfileID, String?, String?)] = []
    var finished: [SwitchOutcome] = []
    var failures: [String] = []

    init(_ cards: [ProfileCard], mode: ProfileMode = .serverUsers) {
        state = ProfilesState(enabled: true, mode: mode, askOnStartup: true, profiles: cards, anyLocked: cards.contains(where: \.locked))
    }

    var services: ProfilePickerModel.Services {
        ProfilePickerModel.Services(
            state: { self.state },
            discover: {},
            checkPIN: { (_, pin) async throws(FlickError) in
                if pin != self.pin { throw .wrongPin }
            },
            switchProfile: { (id, pin, plexPin) async throws(FlickError) -> SwitchOutcome in
                self.switches.append((id, pin, plexPin))
                if let error = self.switchError {
                    self.switchError = nil
                    throw error
                }
                return SwitchOutcome(failed: [])
            },
            finish: { self.finished.append($0) },
            fail: { self.failures.append($0) },
            lightUp: { _ in },
            putOut: { _ in })
    }
}

/// An app over a temporary folder with one connection and these profiles (mode A, nobody picked).
@MainActor
private func app(_ profiles: [Profile], server: ServerDescriptor) throws -> AppModel {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-picker-\(UUID().uuidString)")
    let store = try Store(paths: Paths(root: root))
    try store.saveServers([server])
    var config = ProfilesConfig()
    (config.enabled, config.mode, config.askOnStartup, config.profiles) = (true, .local, true, profiles)
    try store.saveProfiles(config)
    let secrets = MemoryBackend()
    try Secrets.storeToken("t", for: server.id, in: secrets)
    return try AppModel(paths: Paths(root: root), secrets: secrets, makeProvider: { d, _, _ in FakeProvider(descriptor: d) })
}

@MainActor @Suite struct ProfilePickerModelTests {
    /// `nextStage`'s order on screen: the Flick PIN, then the Plex PIN, then
    /// each pending sign-in, then the switch with both PINs.
    @Test func theStagesFollowPinThenPlexPinThenSignIn() async throws {
        let ann = card("Ann", locked: true, accounts: [
            account("Cinema", kind: .plex, plexPin: true),
            account("Home", state: .pending, needsPassword: true),
            account("Den", state: .pending, needsPassword: true),
        ])
        let open = card("Ben")
        let stub = Stub([ann, open])
        let model = ProfilePickerModel(services: stub.services)
        model.endIntro()

        model.choose(ann)
        #expect(model.step?.stage == .pin)
        #expect(model.step?.direct == false, "the avatar rises to the centre for the pad")
        #expect(model.step?.pending.map(\.serverName) == ["Home", "Den"])

        #expect(await model.submitPIN("0000") == .wrong)
        #expect(model.step?.stage == .pin)
        #expect(await model.submitPIN("1234") == .ok)
        #expect(model.step?.stage == .plexPin)

        #expect(model.submitPlexPin("5678") == .ok)
        #expect(model.step?.stage == .signIn)
        #expect(model.step?.signIn == 0)
        model.signedIn()
        #expect(model.step?.stage == .signIn)
        #expect(model.step?.signIn == 1, "the second pending account")
        model.signedIn()
        #expect(model.step?.stage == .loading)
        #expect(!model.back(), "loading cannot be cancelled")

        await model.loading?.value
        #expect(stub.switches.count == 1)
        #expect(stub.switches.first?.0 == ann.id)
        #expect(stub.switches.first?.1 == "1234")
        #expect(stub.switches.first?.2 == "5678")
        #expect(model.landed)
        #expect(stub.finished == [SwitchOutcome(failed: [])])

        // Nothing to type: the avatar stays on its tile and the switch starts.
        let direct = ProfilePickerModel(services: Stub([open]).services)
        direct.endIntro()
        direct.choose(open)
        #expect(direct.step?.direct == true)
        #expect(direct.step?.stage == .loading)
        await direct.loading?.value
    }

    /// plex.tv refuses the Plex PIN during the switch: back on the Plex pad,
    /// saying so; Skip goes on without it.
    @Test func aWrongPlexPinComesBackToThePlexPad() async throws {
        let ann = card("Ann", accounts: [account("Cinema", kind: .plex, plexPin: true)])
        let stub = Stub([ann])
        stub.switchError = .wrongPin
        let model = ProfilePickerModel(services: stub.services)
        model.endIntro()
        model.choose(ann)
        #expect(model.step?.stage == .plexPin)
        #expect(model.submitPlexPin("0000") == .ok)
        await model.loading?.value
        #expect(model.step?.stage == .plexPin)
        #expect(model.step?.plexWrong == true)
        #expect(model.step?.plexPin == nil)
        #expect(stub.finished.isEmpty)

        model.skipPlexPin()
        #expect(model.step?.stage == .loading)
        await model.loading?.value
        #expect(stub.switches.last?.2 == nil, "skipped: no Plex PIN")
        #expect(stub.finished.count == 1)
    }

    /// A wrong Flick PIN stays on the pad and never starts the switch (which
    /// would stop playback in every window); the fifth one locks the profile
    /// and the pad counts down.
    @Test func aWrongPinStaysOnThePadAndALockShowsTheCountdown() async throws {
        let server = FakeProvider.makeDescriptor(name: "A")
        var ann = Profile(name: "Ann", color: Profiles.colors[0], origin: .manual)
        ann.connections = [server.id]
        ann.pin = try PIN.hash("1234")
        let app = try app([ann], server: server)
        await app.start()
        #expect(app.showsPicker)
        let model = ProfilePickerModel(services: .live(app))
        model.endIntro()
        let card = try #require(model.cards.first)
        model.choose(card)
        #expect(model.step?.stage == .pin)

        for attempt in 1...4 {
            #expect(await model.submitPIN("0000") == .wrong, "attempt \(attempt)")
            #expect(model.step?.stage == .pin)
        }
        let fifth = await model.submitPIN("0000")
        guard case .locked(let seconds) = fifth else {
            Issue.record("expected a lockout, got \(fifth)")
            return
        }
        #expect((29...30).contains(seconds))
        #expect(model.step?.stage == .pin, "still on the pad")
        guard case .locked = await model.submitPIN("1234") else {
            Issue.record("the right PIN waits for the lockout too")
            return
        }
        #expect(model.loading == nil, "no switch started")
        #expect(app.switchPhase == .idle)
        #expect(app.profiles.activeID == nil)
        #expect(app.showsPicker)
    }

    /// The tiles on screen are the ones the choice was made on: a switch
    /// reloads the profile list, and nothing may move meanwhile.
    @Test func nothingMovesWhileTheProfileListReloads() async throws {
        let ann = card("Ann"), ben = card("Ben"), cleo = card("Cleo")
        let stub = Stub([ann, ben, cleo])
        let model = ProfilePickerModel(services: stub.services)
        #expect(!model.ready, "the mark breathes first")
        model.endIntro()
        #expect(model.ready)
        #expect(model.cards.map(\.name) == ["Ann", "Ben", "Cleo"])

        // Discovery changes the list before anyone is picked: it shows.
        stub.state.profiles = [ben, cleo, ann]
        #expect(model.cards.map(\.name) == ["Ben", "Cleo", "Ann"])

        model.choose(ben)
        #expect(model.step?.direct == true)
        // The switch reloads the profiles (another order, someone gone, a new active one).
        stub.state.profiles = [cleo]
        stub.state.active = ben.id
        #expect(model.cards.map(\.name) == ["Ben", "Cleo", "Ann"], "frozen while the switch runs")
        #expect(model.onTiles)
        #expect(model.light == ben.color)

        // A second pick while one runs changes nothing.
        model.choose(cleo)
        #expect(model.step?.id == ben.id)
        await model.loading?.value
        #expect(model.cards.map(\.name) == ["Ben", "Cleo", "Ann"])
    }

    /// The shell (and Home) stays alive under the picker: once a switch
    /// lands, Home seeds the ambience from its first title before the
    /// picker's removal ends. The picker going away must not put that out
    /// (on the desktop Home mounts after the picker unmounts).
    @Test func aLandedSwitchKeepsTheAmbienceHomeSeeded() async throws {
        let server = FakeProvider.makeDescriptor(name: "A")
        var ann = Profile(name: "Ann", color: Profiles.colors[0], origin: .manual)
        ann.connections = [server.id]
        let app = try app([ann], server: server)
        await app.start()
        let model = ProfilePickerModel(services: .live(app))
        model.endIntro()
        model.lightChanged()
        #expect(app.ambient.palette?.accent == Profiles.colors[0], "the picker's light")

        model.choose(try #require(model.cards.first))
        await model.loading?.value
        #expect(model.landed)
        #expect(app.ambient.palette == nil, "the switch put the picker's light out")

        // Home, alive under the picker, seeds its light from its first title.
        let title = ItemRef(server: server.id, key: "1")
        let first = MediaItem(id: title, kind: .movie, title: "First",
                              images: ImageSet(backdrop: ImageRef(item: title, kind: .backdrop, tag: "b")))
        app.ambient.show(first)
        model.disappeared()
        #expect(app.ambient.item == title, "Home's title is still the ambience")
        for _ in 0..<200 where app.ambient.image == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.ambient.image == first.images.backdrop, "and its artwork lands")
    }

    /// Nobody landed (another window's pick closed it, or it went away
    /// mid-choice): the picker's own light goes with it.
    @Test func thePickersLightGoesWithItWhenNothingElseLitTheAmbience() async throws {
        let server = FakeProvider.makeDescriptor(name: "A")
        let ann = Profile(name: "Ann", color: Profiles.colors[2], origin: .manual)
        let app = try app([ann], server: server)
        await app.start()
        let model = ProfilePickerModel(services: .live(app))
        model.endIntro()
        model.lightChanged()
        #expect(app.ambient.palette?.accent == Profiles.colors[2])
        model.disappeared()
        #expect(app.ambient.palette == nil)
    }

    /// "Other User" in mode B, "Add Profile" in modes A/C; Back cancels a choice.
    @Test func theAddTileAndBackFollowTheDesktop() async throws {
        let ann = card("Ann", locked: true)
        let b = Stub([ann])
        let model = ProfilePickerModel(services: b.services)
        model.endIntro()
        #expect(model.addLabel == "Other User")
        model.add()
        #expect(model.otherUser)
        #expect(model.editing == nil)

        model.otherUser = false
        model.choose(ann)
        #expect(model.back())
        #expect(model.step == nil)
        #expect(!model.back(), "on the tiles there is nowhere to go back to")

        // Modes A/C: "+" opens a new profile's sheet (created on save, R-C3-1);
        // a tile's Edit opens that profile's.
        let a = Stub([ann], mode: .local)
        let local = ProfilePickerModel(services: a.services)
        local.endIntro()
        #expect(local.addLabel == "Add Profile")
        local.add()
        #expect(local.editing == .new)
        local.edit(ann)
        #expect(local.editing == .new, "one sheet at a time")
        local.editing = nil
        local.edit(ann)
        #expect(local.editing == .card(ann))
    }

    /// A pick named on arrival (`?pick=`) opens that profile once the intro is over.
    @Test func aProfileNamedOnArrivalIsChosenOnceReady() async throws {
        let ann = card("Ann", locked: true), ben = card("Ben")
        let model = ProfilePickerModel(services: Stub([ann, ben]).services, pick: ann.id)
        #expect(model.step == nil)
        model.endIntro()
        #expect(model.step?.id == ann.id)
        #expect(model.step?.stage == .pin)
    }
}
