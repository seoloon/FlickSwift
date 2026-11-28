import Foundation
import FlickCore
import FlickNet
import FlickCatalog

/// What the profile sheets, Settings › Profiles and the quick switch ask of
/// the app (`live`), of the debug sample, or of a test. No view here.
struct ProfileActions {
    var state: @MainActor () -> ProfilesState
    /// Every connection on this device, not just the active profile's
    /// (`allServersQuery`): a profile sheet links them (mode C) and never
    /// offers to remove or turn one off (R-C3-2).
    var connections: @MainActor () -> [ServerEntry]
    /// A profile switch is under way (`useProfileSwitch` not idle).
    var isSwitching: @MainActor () -> Bool
    var configure: @MainActor (_ enabled: Bool, _ mode: ProfileMode, _ askOnStartup: Bool, _ pin: String?) async throws(FlickError) -> Void
    var checkPIN: @MainActor (ProfileID, String) async throws(FlickError) -> Void
    var create: @MainActor (_ name: String, _ color: String) async throws(FlickError) -> ProfileID
    var update: @MainActor (ProfileID, ProfileEdit, _ pin: String?, _ ownerPin: String?) async throws(FlickError) -> Void
    var setPIN: @MainActor (ProfileID, _ current: String?, _ next: String?) async throws(FlickError) -> Void
    var detach: @MainActor (ProfileID, ServerID, _ pin: String?) async throws(FlickError) -> Void
    var merge: @MainActor (_ from: ProfileID, _ into: ProfileID, _ pin: String?, _ intoPin: String?) async throws(FlickError) -> Void
    var unmerge: @MainActor (ProfileID, _ pin: String?) async throws(FlickError) -> Void
    /// Returns the connections no profile uses any more.
    var delete: @MainActor (ProfileID, _ pin: String?) async throws(FlickError) -> [ServerID]
    /// Forgets connections nobody uses (after a delete).
    var removeConnections: @MainActor ([ServerID]) async throws(FlickError) -> Void
    var switchProfile: @MainActor (ProfileID, _ pin: String?) async throws(FlickError) -> SwitchOutcome
    /// "Who's watching?", opened on `pick` when it names someone.
    var openPicker: @MainActor (_ pick: ProfileID?) -> Void
    /// Another screen of this window (Add a Server, Preferences, Manage Profiles).
    var open: @MainActor (Route) -> Void
    /// A short message (done, or what did not answer).
    var show: @MainActor (String) -> Void
    /// An error to show (sentence and code).
    var fail: @MainActor (String) -> Void
}

extension ProfileActions {
    /// The running app, from Settings › Profiles in `window`: every change
    /// goes through `changeProfiles`, which follows it (someone else in
    /// use: the previous profile's data goes) and leaves `window` where it
    /// is, as the desktop stays on Settings, instead of sending it Home.
    @MainActor static func live(_ app: AppModel, keeping window: Router) -> Self {
        make(app, window: window, keep: true)
    }

    /// The running app, from "Who's watching?" or the quick switch in
    /// `window`: a change of the profile in use sends every window Home.
    @MainActor static func live(_ app: AppModel, in window: Router) -> Self {
        make(app, window: window, keep: false)
    }

    @MainActor private static func make(_ app: AppModel, window router: Router, keep: Bool) -> Self {
        let window: Router? = keep ? router : nil
        return Self(
            state: { app.profiles.state },
            connections: { app.registry.entries(all: true) },
            isSwitching: { app.switchPhase != .idle },
            configure: { (enabled, mode, ask, pin) async throws(FlickError) in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) in
                    try await p.configure(enabled: enabled, mode: mode, askOnStartup: ask, pin: pin)
                }
            },
            checkPIN: { (id, pin) async throws(FlickError) in try await app.profiles.checkPIN(id, pin) },
            create: { (name, color) async throws(FlickError) -> ProfileID in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) -> ProfileID in try p.create(name: name, color: color) }
            },
            update: { (id, edit, pin, ownerPin) async throws(FlickError) in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) in
                    try await p.update(id, edit: edit, pin: pin, ownerPin: ownerPin)
                }
            },
            setPIN: { (id, current, next) async throws(FlickError) in
                try await app.profiles.setPIN(id, current: current, next: next)
                #if os(tvOS)
                // The profile in use just got a PIN: its titles leave the Top Shelf at once.
                if next != nil, id == app.profiles.activeID { await app.topShelf.clear() }
                #endif
            },
            detach: { (id, connection, pin) async throws(FlickError) in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) in try await p.detach(id, connection: connection, pin: pin) }
            },
            merge: { (from, into, pin, intoPin) async throws(FlickError) in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) in
                    try await p.merge(from: from, into: into, pin: pin, intoPin: intoPin)
                }
            },
            unmerge: { (id, pin) async throws(FlickError) in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) in try await p.unmerge(id, pin: pin) }
            },
            delete: { (id, pin) async throws(FlickError) -> [ServerID] in
                try await app.changeProfiles(keeping: window) { (p) async throws(FlickError) -> [ServerID] in try await p.delete(id, pin: pin) }
            },
            removeConnections: { (ids) async throws(FlickError) in
                do {
                    for id in ids { try await app.registry.remove(id) }
                } catch {
                    await app.reloadLibraries()
                    throw error as? FlickError ?? HTTPClient.map(error)
                }
                await app.reloadLibraries()
            },
            switchProfile: { (id, pin) async throws(FlickError) -> SwitchOutcome in try await app.switchProfile(id, pin: pin, plexPin: nil) },
            openPicker: { app.openPicker(pick: $0) },
            open: { router.go($0) },
            show: { app.show($0) },
            fail: { app.show($0) })
    }

    /// `window`'s actions: the app's, or in debug builds the sample
    /// profiles (`ProfilesDemo`). `keeping`: from Settings › Profiles.
    @MainActor static func of(_ app: AppModel, window: Router, keeping: Bool = false) -> Self {
        #if DEBUG
        if ProfilesDemo.inShell { return ProfilesDemo.actions(app, window: window) }
        #endif
        return keeping ? .live(app, keeping: window) : .live(app, in: window)
    }

    #if DEBUG
    /// Actions that change nothing, over `state` (tests and the debug sample).
    static func inert(state: @escaping @MainActor () -> ProfilesState) -> Self {
        Self(
            state: state,
            connections: { [] },
            isSwitching: { false },
            configure: { (_, _, _, _) async throws(FlickError) in },
            checkPIN: { (_, _) async throws(FlickError) in },
            create: { (_, _) async throws(FlickError) -> ProfileID in ProfileID() },
            update: { (_, _, _, _) async throws(FlickError) in },
            setPIN: { (_, _, _) async throws(FlickError) in },
            detach: { (_, _, _) async throws(FlickError) in },
            merge: { (_, _, _, _) async throws(FlickError) in },
            unmerge: { (_, _) async throws(FlickError) in },
            delete: { (_, _) async throws(FlickError) -> [ServerID] in [] },
            removeConnections: { (_) async throws(FlickError) in },
            switchProfile: { (_, _) async throws(FlickError) -> SwitchOutcome in SwitchOutcome(failed: []) },
            openPicker: { _ in },
            open: { _ in },
            show: { _ in },
            fail: { _ in })
    }
    #endif
}
