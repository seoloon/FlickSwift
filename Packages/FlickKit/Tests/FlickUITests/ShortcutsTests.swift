import Testing
import SwiftUI
@testable import FlickUI

@Suite struct ShortcutsTests {
    @Test func homeIsCommandOne() {
        let items = Shortcuts.goItems(NavItems.items(libraries: [], servers: []))
        #expect(items.first?.0.id == "home")
        #expect(items.first?.1 == "1")
    }

    @Test func settingsAndSearchHaveNoNumber() {
        let ids = Shortcuts.goItems(NavItems.items(libraries: [], servers: [])).map { $0.0.id }
        #expect(!ids.contains("settings") && !ids.contains("search"))
        #expect(ids == ["home", "libraries"])
    }

    /// Twelve entries before Search and Settings: only ⌘1…⌘9.
    @Test func atMostNineNumbers() {
        let libraries = (0..<12).map { NavItem(id: "lib\($0)", route: .libraries(kind: nil), label: "Lib \($0)", icon: "film") }
        let nav = libraries + [NavItem(id: "search", route: .search, label: "Search", icon: "magnifyingglass"),
                               NavItem(id: "settings", route: .settings(section: nil), label: "Settings", icon: "gearshape")]
        let items = Shortcuts.goItems(nav)
        #expect(items.count == 9)
        #expect(items.map { $0.1 } == ["1", "2", "3", "4", "5", "6", "7", "8", "9"])
        #expect(items.map { $0.0.id } == Array(libraries.prefix(9).map(\.id)))
    }

    @Test func playbackShortcutsAreOffWhileTyping() {
        #expect(Shortcuts.playbackEnabled(playerOpen: true, textEditing: true) == false)
        #expect(Shortcuts.playbackEnabled(playerOpen: true, textEditing: false) == true)
        #expect(Shortcuts.playbackEnabled(playerOpen: false, textEditing: false) == false)
    }
}
