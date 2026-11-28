import Foundation
import Observation
import FlickCore

/// Every screen of the app. Top-level destinations (the navigation entries)
/// replace the stack; the others are drill-downs pushed on top of it.
public enum Route: Hashable, Sendable {
    case home
    /// Movies, TV Shows (filtered by kind) or every library (`nil`).
    case libraries(kind: LibraryKind?)
    case library(ItemRef)
    /// A title, with the navigation section it was opened from (desktop
    /// `navSection` in the history state); empty when opened directly.
    case item(ItemRef, section: String)
    case favorites
    /// Watch Together: create or join a room, then follow it.
    case watch
    /// A person (`personPath`): `name` is what the title's credit said, `from`
    /// the title whose cast they were opened from (it helps TMDB find them).
    /// Stays in the section it was opened from, like a library.
    case person(ItemRef, name: String, from: ItemRef?)
    case search
    /// Server management, for an administrator account (D-C5-13: no tab on the iPhone).
    case admin
    /// Diagnostics, opened from Settings › Advanced (`/debug`).
    case debug
    case genre(ItemKind, String)
    /// `personal`: "Your Preferences" (the desktop's `?personal=1`), only
    /// the sections saved for the profile in use.
    /// `tab`: the tab of Settings › Flick Server (`connection`, `watch`, `downloads`).
    case settings(section: String?, personal: Bool = false, tab: String? = nil)

    /// The navigation entries: Back from their content does not leave them.
    var isTopLevel: Bool {
        switch self {
        case .home, .libraries, .favorites, .watch, .search, .admin, .settings: true
        case .library, .item, .person, .genre, .debug: false
        }
    }
}

/// A dialog on screen, closed by Back unless it says otherwise.
struct PresentedDialog: Hashable, Sendable {
    var id: String
    var dismissible: Bool
}

/// A window's history. Port of the react-router history plus `lib/history.ts`:
/// a top-level destination (root) and the drill-downs above it. One per
/// scene (`RootView`): windows navigate independently.
///
/// The player is an overlay of the router (D9), not a page of the stack:
/// Back closes the open dialog first, then the player, otherwise goes one
/// step down the stack; at the top level it does nothing (the tvOS Menu
/// convention: the system leaves the app).
@MainActor @Observable
public final class Router {
    public private(set) var root: Route = .home
    /// Drill-downs above `root`, most recent last.
    public private(set) var path: [Route] = []
    /// The navigation entry that is highlighted (`NavItems` ids).
    public private(set) var section: String = "home"
    private(set) var dialog: PresentedDialog?
    /// The playback on screen over the current page (the desktop's `/play`).
    private(set) var player: PlayIntent?
    /// Bumped by `startOver`: every screen of this window is built afresh.
    private(set) var epoch = 0

    /// Section of each `path` entry, so Back restores the highlight.
    @ObservationIgnored private var sections: [String] = []

    /// A `flickserver://` link that was opened (D-C5-9): Connection puts it in its
    /// field, and nothing is saved until Connect. In memory only, until taken.
    private(set) var invitationDraft: String?

    #if os(tvOS)
    /// Bumped when the remote leaves the bar down into Settings (`FrameShell`):
    /// the screen puts focus on its open section (`SettingsView`).
    private(set) var settingsEntry = 0
    func enterSettingsFromBar() { settingsEntry += 1 }
    #endif

    public init() {}

    /// The route on screen.
    public var current: Route { path.last ?? root }

    /// Port of `hasAppHistory`: true only past the first in-app entry, i.e.
    /// when there is something of ours to go back to.
    public var hasAppHistory: Bool { !path.isEmpty }

    /// Opens `route`. A top-level destination replaces the stack (choosing
    /// the current entry again goes back to its top); a drill-down is pushed
    /// with its section (a library keeps the one it was opened from).
    public func go(_ route: Route) {
        dialog = nil
        player = nil
        if route.isTopLevel {
            root = route
            path = []
            sections = []
            section = NavItems.section(for: route)
            return
        }
        // A library or a person keeps the section it was opened from (the
        // desktop carries the library's kind in its URL instead); a title
        // carries its own; every other page has a fixed section (`navSection`).
        let next: String = switch route {
        case .library, .person: section
        default: NavItems.section(for: route)
        }
        path.append(route)
        sections.append(next)
        section = next
    }

    /// Back: the dialog, else the player, else the stack; nothing at the top level.
    public func back() {
        if let dialog {
            if dialog.dismissible { self.dialog = nil }
            return
        }
        if player != nil {
            player = nil
            return
        }
        guard !path.isEmpty else { return }
        path.removeLast()
        sections.removeLast()
        section = sections.last ?? NavItems.section(for: root)
    }

    /// A `flickserver://` link opened from outside: Settings › Flick Server › Connection with the
    /// field filled, never saved by this (a link from a web page must not replace the server silently).
    @discardableResult
    func openInvitation(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "flickserver" else { return false }
        invitationDraft = url.absoluteString
        go(.settings(section: SettingsSection.flickserver.rawValue, tab: FlickServerTab.connection.rawValue))
        return true
    }

    /// The opened link, once: it is not kept after the field has it.
    func takeInvitationDraft() -> String? {
        defer { invitationDraft = nil }
        return invitationDraft
    }

    /// The Back button (`goBack`): one step back, or Home when there is no
    /// history of ours behind (a page opened directly).
    public func goBack() {
        if hasAppHistory { back() } else { go(.home) }
    }

    /// Back to Home with every screen built afresh (another profile in
    /// use: nothing the previous one loaded survives in a screen's state).
    /// `keepingDialog`: the dialog on screen stays (one drawn over the
    /// pages, by "Who's watching?", which is not rebuilt).
    func startOver(keepingDialog: Bool = false) {
        let kept = keepingDialog ? dialog : nil
        go(.home)
        dialog = kept
        epoch &+= 1
    }

    /// Opens the player over the current page (`playPath`).
    func play(_ intent: PlayIntent) {
        dialog = nil
        player = intent
    }

    /// The player was left: the page under it shows again.
    func closePlayer() {
        player = nil
    }

    func present(dialog id: String, dismissible: Bool = true) {
        dialog = PresentedDialog(id: id, dismissible: dismissible)
    }

    /// Closes `id` if it is the dialog on screen.
    func dismissDialog(_ id: String) {
        if dialog?.id == id { dialog = nil }
    }
}
