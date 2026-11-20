import Foundation
import Observation
import FlickCore
import FlickStorage
import FlickCatalog

/// What "Who's watching?" goes through (`ProfilePicker.tsx`): the intro,
/// the choice, what must be typed in `nextStage` order (Flick PIN, Plex
/// PIN, one-time sign-ins), then the switch and the landing. No view here.
@MainActor @Observable
final class ProfilePickerModel {
    /// What the picker asks of the app (`live`), or of a test.
    struct Services {
        var state: @MainActor () -> ProfilesState
        /// Silent refresh of the server users; the cached list shows meanwhile.
        var discover: @MainActor () async -> Void
        var checkPIN: @MainActor (ProfileID, String) async throws(FlickError) -> Void
        var switchProfile: @MainActor (ProfileID, _ pin: String?, _ plexPin: String?) async throws(FlickError) -> SwitchOutcome
        /// Modes A/C: a new hand-made profile (R-C3-1; Task 10 opens the editor instead).
        var addProfile: @MainActor (_ name: String, _ color: String) async throws(FlickError) -> Void
        /// The switch went through and the ring closed: the picker leaves.
        var finish: @MainActor (SwitchOutcome) -> Void
        /// An error to show (sentence and code).
        var fail: @MainActor (String) -> Void
        /// The picker's light, `light`, on the ambience.
        var lightUp: @MainActor (String) -> Void
        /// The picker went away: its light goes with it, unless something
        /// else lit the ambience since (Home, after a landed switch).
        var putOut: @MainActor (String) -> Void
    }

    /// The chosen profile. The card and the tiles are kept: a switch reloads
    /// the profile list, and nothing on screen may move meanwhile. `direct`:
    /// nothing to type, so the avatar stays on its tile; otherwise it rises
    /// to the centre for the pad.
    struct Step: Equatable {
        var id: ProfileID
        var card: ProfileCard
        var cards: [ProfileCard]
        var direct: Bool
        var stage: PickStage
        var pin: String?
        var plexPin: String?
        var pending: [ProfileAccount]
        var signIn = 0
        var plexWrong = false
    }

    /// `INTRO_MS`: the mark breathes this long before the people come in.
    static let intro: Duration = .milliseconds(700)
    /// The ring closes, then the picker leaves.
    static let landing: Duration = .milliseconds(280)

    private(set) var introducing = true
    private(set) var step: Step?
    /// The switch is through: the ring closes.
    private(set) var landed = false
    /// The "Other User" dialog (mode B).
    var otherUser = false
    /// The tile under focus or the pointer; `nil` on the add tile.
    var focused: ProfileID?
    /// The switch in flight, if any (tests wait on it).
    @ObservationIgnored private(set) var loading: Task<Void, Never>?

    @ObservationIgnored private let services: Services
    /// A profile to open once the intro is over (`?pick=`: the switcher's
    /// way in for a profile that needs typing).
    @ObservationIgnored private var pick: ProfileID?

    init(services: Services, pick: ProfileID? = nil) {
        self.services = services
        self.pick = pick
    }

    // MARK: What shows

    var state: ProfilesState { services.state() }

    var cards: [ProfileCard] { step?.cards ?? ProfileHelpers.visibleProfiles(state.profiles) }

    var ready: Bool { !introducing }

    /// The tiles stay while nothing is typed.
    var onTiles: Bool { step.map(\.direct) ?? true }

    /// The light follows the chosen, else the focused, else the first profile.
    var light: String? {
        (step?.card ?? cards.first { $0.id == focused } ?? cards.first)?.color
    }

    var addLabel: String { state.mode == .serverUsers ? L("Other User") : L("Add Profile") }

    /// The account signing in now (stage `.signIn`).
    var signingIn: ProfileAccount? {
        guard let step, step.stage == .signIn, step.pending.indices.contains(step.signIn) else { return nil }
        return step.pending[step.signIn]
    }

    // MARK: Intro

    /// The intro (`INTRO_MS`) with a silent discovery alongside.
    func appear() async {
        async let discovery: Void = services.discover()
        try? await Task.sleep(for: Self.intro)
        if !Task.isCancelled { endIntro() }
        await discovery
    }

    func endIntro() {
        guard introducing else { return }
        introducing = false
        if let id = pick, step == nil, let card = cards.first(where: { $0.id == id }) { choose(card) }
        pick = nil
    }

    // MARK: Choosing

    /// One choice at a time: a second pick while one runs changes nothing.
    func choose(_ card: ProfileCard) {
        guard ready, step == nil else { return }
        landed = false
        let stage = ProfileHelpers.nextStage(card, after: nil)
        step = Step(id: card.id, card: card, cards: cards, direct: stage == .loading, stage: stage,
                    pending: ProfileHelpers.pendingSignIns(card))
        if stage == .loading { startLoading() }
    }

    /// Back cancels a choice, except while it loads. `false`: nothing to go back to.
    @discardableResult
    func back() -> Bool {
        guard let step, step.stage != .loading else { return false }
        self.step = nil
        return true
    }

    /// Back is taken (a choice to cancel, or loading, which waits).
    var backHandled: Bool { step != nil }

    private func advance(_ change: (inout Step) -> Void = { _ in }) {
        guard var next = step else { return }
        change(&next)
        next.stage = ProfileHelpers.nextStage(next.card, after: next.stage)
        step = next
        if next.stage == .loading { startLoading() }
    }

    /// The Flick PIN, checked before anything else: a wrong one never starts
    /// the switch (which stops playback in every window).
    func submitPIN(_ pin: String) async -> PinResult {
        guard let id = step?.id else { return .wrong }
        do {
            try await services.checkPIN(id, pin)
            guard step?.id == id, step?.stage == .pin else { return .wrong }
            advance { $0.pin = pin }
            return .ok
        } catch {
            switch ProfileHelpers.pinError(error) {
            case .wrong: return .wrong
            case .locked(let seconds): return .locked(seconds)
            case nil:
                services.fail(errorText(error))
                return .wrong
            }
        }
    }

    /// plex.tv checks it while loading.
    func submitPlexPin(_ pin: String) -> PinResult {
        guard step?.stage == .plexPin else { return .wrong }
        advance {
            $0.plexPin = pin
            $0.plexWrong = false
        }
        return .ok
    }

    /// Without the Plex PIN the member's servers stay unavailable; the rest loads.
    func skipPlexPin() {
        guard step?.stage == .plexPin else { return }
        advance {
            $0.plexPin = nil
            $0.plexWrong = false
        }
    }

    /// The account signed in, or was skipped: the next one, else on.
    func signedIn() {
        guard let step, step.stage == .signIn else { return }
        if step.signIn + 1 < step.pending.count {
            self.step?.signIn += 1
        } else {
            advance()
        }
    }

    // MARK: Loading

    /// Switches, closes the ring, then lands. A wrong Plex PIN goes back to
    /// the Plex pad; anything else is shown and the choice is undone.
    private func startLoading() {
        guard let step else { return }
        loading = Task { [self] in
            do {
                let outcome = try await services.switchProfile(step.id, step.pin, step.plexPin)
                guard self.step?.id == step.id else { return }
                landed = true
                try? await Task.sleep(for: Self.landing)
                services.finish(outcome)
            } catch {
                guard self.step?.id == step.id else { return }
                if ProfileHelpers.pinError(error) == .wrong, step.plexPin != nil {
                    var retry = step
                    retry.stage = .plexPin
                    retry.plexPin = nil
                    retry.plexWrong = true
                    self.step = retry
                    return
                }
                services.fail(errorText(error))
                self.step = nil
            }
        }
    }

    // MARK: Light

    /// The light follows `light` while the picker shows.
    func lightChanged() {
        if let light { services.lightUp(light) }
    }

    /// The picker is gone (`ambientReset` on unmount). The shell stays
    /// alive under it here: Home may already have seeded its light, which
    /// stays.
    func disappeared() {
        if let light { services.putOut(light) }
    }

    // MARK: Adding

    /// The add tile: "Other User" in mode B, a new profile in modes A/C.
    func add() async {
        guard step == nil else { return }
        let state = state
        if state.mode == .serverUsers {
            otherUser = true
            return
        }
        // The editor (Task 10) asks the name; until then a numbered one.
        let color = Profiles.colors[state.profiles.count % Profiles.colors.count]
        do {
            try await services.addProfile(L("Profile \(state.profiles.count + 1)"), color)
        } catch {
            services.fail(errorText(error))
        }
    }
}

extension ProfilePickerModel.Services {
    /// The running app's profiles, switch and messages.
    static func live(_ app: AppModel) -> Self {
        Self(
            state: { app.profiles.state },
            discover: { _ = await app.profiles.discover() },
            checkPIN: { (id, pin) async throws(FlickError) in try await app.profiles.checkPIN(id, pin) },
            switchProfile: { (id, pin, plexPin) async throws(FlickError) -> SwitchOutcome in
                try await app.switchProfile(id, pin: pin, plexPin: plexPin)
            },
            addProfile: { (name, color) async throws(FlickError) in
                try await app.changeProfiles { (p) async throws(FlickError) in _ = try p.create(name: name, color: color) }
            },
            finish: { outcome in
                app.showsPicker = false
                if !outcome.failed.isEmpty {
                    app.show(L("\(outcome.failed.joined(separator: ", ")) did not answer"), detail: L("The rest of your library is here."))
                }
            },
            fail: { app.show($0) },
            lightUp: { app.ambient.show(color: $0) },
            putOut: { app.ambient.putOut(color: $0) })
    }
}
