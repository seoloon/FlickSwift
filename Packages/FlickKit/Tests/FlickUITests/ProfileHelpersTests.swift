import Testing
import Foundation
import FlickCore
@testable import FlickUI

/// Port of `profiles.test.ts` (the helpers; the switch sequence is `ProfileSwitchFlowTests`).
@Suite struct ProfileHelpersTests {
    private func account(kind: ProviderKind = .jellyfin, state: AccountState = .connected,
                         connection: ServerID? = ServerID(), needsPassword: Bool = false, plexPin: Bool = false) -> ProfileAccount {
        ProfileAccount(kind: kind, serverName: "Home", userName: "Antoine", state: state, connection: connection,
                       baseURL: URL(string: "http://home.local/")!, needsPassword: needsPassword, plexPin: plexPin)
    }

    private func card(id: String = "p1", locked: Bool = false, hidden: Bool = false, accounts: [ProfileAccount]? = nil) -> ProfileCard {
        ProfileCard(id: ProfileID(uuid: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(id.last!)")!), name: "Antoine", color: "#5e8bff",
                    locked: locked, hidden: hidden, merged: false, accounts: accounts ?? [account()])
    }

    @Test func makesInitialsFromOneOrTwoWords() {
        #expect(ProfileHelpers.initials("antoine") == "A")
        #expect(ProfileHelpers.initials("  Élodie  Martin ") == "ÉM")
        #expect(ProfileHelpers.initials("") == "?")
    }

    @Test func hidesHiddenProfiles() {
        #expect(ProfileHelpers.visibleProfiles([card(), card(id: "p2", hidden: true)]).map(\.id) == [card().id])
    }

    @Test func offersThePickerOnlyWhenAVisibleProfileHasAnAccount() {
        #expect(!ProfileHelpers.anyPickable([card(accounts: []), card(id: "p2", hidden: true)]))
        #expect(ProfileHelpers.anyPickable([card(accounts: []), card(id: "p2")]))
    }

    @Test func findsWhatMustBeTypedBeforeEntering() {
        let c = card(accounts: [account(), account(state: .pending, connection: nil, needsPassword: true), account(kind: .plex, plexPin: true)])
        var locked = c
        locked.locked = true
        #expect(ProfileHelpers.pendingSignIns(c).count == 1)
        #expect(ProfileHelpers.needsPlexPin(c))
        #expect(ProfileHelpers.nextStage(c, after: nil) == .plexPin)
        #expect(ProfileHelpers.nextStage(locked, after: nil) == .pin)
        #expect(ProfileHelpers.nextStage(c, after: .plexPin) == .signIn)
        #expect(ProfileHelpers.nextStage(c, after: .signIn) == .loading)
        #expect(ProfileHelpers.nextStage(card(), after: nil) == .loading)
    }

    @Test func describesWhereAnAccountComesFrom() {
        #expect(ProfileHelpers.accountTitle(account()) == "Antoine on Home (Jellyfin)")
        #expect(ProfileHelpers.accountTitle(account(state: .pending)) == "Antoine on Home (Jellyfin) · sign-in needed")
        #expect(ProfileHelpers.accountTitle(account(kind: .plex, state: .offline)) == "Antoine on Home (Plex) · offline")
        #expect(ProfileHelpers.accountTitle(account(state: .disabled)) == "Antoine on Home (Jellyfin) · off")
    }

    @Test func readsPinErrors() {
        #expect(ProfileHelpers.pinError(FlickError.wrongPin) == .wrong)
        #expect(ProfileHelpers.pinError(FlickError.pinLocked(42)) == .locked(42))
        #expect(ProfileHelpers.pinError(FlickError.network("down")) == nil)
    }

    @Test func gradientMixesTheColourWithWhiteAndBlack() {
        let g = ProfileHelpers.gradientStops(for: "#ff0000")
        #expect(g.count == 3)
        // 80 % red + 20 % white; the colour itself; 55 % red + 45 % black.
        #expect(abs(g[0].r - 1) < 0.001 && abs(g[0].g - 0.2) < 0.001)
        #expect(abs(g[1].r - 1) < 0.001 && g[1].g == 0)
        #expect(abs(g[2].r - 0.55) < 0.001)
        #expect(ProfileHelpers.gradientStops(for: "nonsense").count == 3)
    }
}
