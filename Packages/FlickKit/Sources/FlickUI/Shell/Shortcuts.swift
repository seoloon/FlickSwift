import SwiftUI

/// The menus' keys (macOS and iPadOS, `FlickCommands`), decided here so
/// they can be tested without a menu bar.
enum Shortcuts {
    /// Go's numbered entries: Home ⌘1, then each navigation entry in the
    /// sidebar's order, up to ⌘9. Settings (⌘,) and Search (⌘F, macOS only) have their own.
    static func goItems(_ nav: [NavItem]) -> [(NavItem, KeyEquivalent)] {
        let numbered = nav.filter { $0.id != "settings" && $0.id != "search" }.prefix(9)
        return zip(numbered, 1...).map { item, n in (item, KeyEquivalent(Character("\(n)"))) }
    }

    /// Playback's items act only with the player open, and never while a
    /// text field has the keys: ⌘← / ⌘→ / ⌘↑ / ⌘↓ move its cursor there.
    static func playbackEnabled(playerOpen: Bool, textEditing: Bool) -> Bool {
        playerOpen && !textEditing
    }
}

/// What the menus act on: the active window's (`focusedSceneValue`), never a global.
extension FocusedValues {
    /// The window's router (`RootView`).
    @Entry var windowRouter: Router?
    /// The window's player, while it is open (`PlayerScreen`).
    @Entry var playerModel: PlayerModel?
    /// A text field has the keys (`FlickTextField`, the room chat's included).
    @Entry var textEditing: Bool?
}
