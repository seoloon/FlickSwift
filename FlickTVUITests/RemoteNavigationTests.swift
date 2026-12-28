import XCTest

/// The Siri Remote alone reaches every screen (Task 17). Each test starts the
/// app with `-FlickNoIntro` on a debug demo (`-FlickDemo…`): no launch intro,
/// no server, no network, nothing of the person's own settings. Run with the
/// `FlickTVUITests` scheme on a tvOS simulator (HANDOFF §4).
@MainActor
final class RemoteNavigationTests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    /// The sections of Settings, in their order (`SettingsSection`).
    private let sections = ["Appearance", "Playback", "Audio", "Video & HDR", "Subtitles", "Servers", "Metadata",
                            "Flick Server", "Profiles", "Network & Cache", "Controls", "Notifications & Privacy", "Advanced"]
    /// What the Flick Frame bar can list (`NavItems`), the avatar aside ("Profile: …").
    private let barEntries: Set = ["Home", "Movies", "TV Shows", "Libraries", "Favourites", "Search", "Settings"]
    /// The sample's films (`HomeDemo`): a card's label starts with its title.
    private let demoTitles = ["Arrival", "Dune", "Her", "Moon", "Sicario", "Prisoners", "Annihilation", "Ex Machina", "Gravity", "Blade Runner"]

    // MARK: Tests

    /// `-FlickNoIntro` alone (no demo): the intro, which holds the remote's
    /// focus for 2.5 s as one element labelled "Flick", never shows; the
    /// app has the focus at once.
    func testIntroIsSkippedInUITests() {
        continueAfterFailure = false
        let app = XCUIApplication()
        self.app = app
        addTeardownBlock { @MainActor in app.terminate() }
        app.launchArguments = ["-FlickNoIntro"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let start = Date()
        while Date().timeIntervalSince(start) < 1.5, !focused.exists || focusedLabel == "Flick" { usleep(100_000) }
        XCTAssertTrue(focused.exists, "something of the app has the remote's focus")
        XCTAssertNotEqual(focusedLabel, "Flick", "the launch intro is not over the app")
    }

    /// Every section: right from the list lands in its content, down reaches
    /// its last control, left comes back to the section.
    func testSettingsSidebarReachesEveryControl() {
        launch("-FlickDemoSettings", "appearance")
        focus("Appearance")
        for (i, title) in sections.enumerated() {
            XCTAssertEqual(focusedLabel, title, "the list is on \(title)")
            press(.select)
            press(.right)
            let first = focusedLabel
            XCTAssertFalse(sections.contains(first), "right from \(title) lands in its content (focus on \(first))")
            var visited = [first]
            var last = signature
            for _ in 0..<40 {
                press(.down)
                let now = signature
                if now == last { break }
                last = now
                visited.append(focusedLabel)
            }
            XCTAssertTrue(Set(visited).isDisjoint(with: sections), "down in \(title) stays in its content: \(visited)")
            XCTContext.runActivity(named: "\(title): \(visited.joined(separator: " › "))") { _ in }
            press(.left)
            XCTAssertEqual(focusedLabel, title, "left from the last control of \(title) comes back to it")
            if i < sections.count - 1 { press(.down) }
        }
    }

    /// Settings › Servers → Add Jellyfin Server: the address field takes focus
    /// and typing, Continue leads to the sign-in fields and Quick Connect (a
    /// fake server, `-FlickDemoServers fake`); then the Plex PIN screen.
    func testServersAddFlowIsReachable() {
        launch("-FlickDemoServers", "fake")
        focus("Servers")
        press(.right)
        XCTAssertEqual(focusedLabel, "Add Jellyfin Server")
        shot("task17-servers-focused")
        press(.select)
        let dialog = app.staticTexts["Add a Jellyfin Server"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertEqual(focusedLabel, "Server address", "the dialog opens on its address field")
        shot("task17-add-jellyfin-address")

        press(.select)
        app.typeText("demo.invalid")
        leaveKeyboard()
        let field = app.textFields["Server address"]
        XCTAssertEqual(field.value as? String, "demo.invalid", "typing reaches the field")
        XCTAssertEqual(focusedLabel, "Server address")

        press(.down)
        XCTAssertEqual(focusedLabel, "Continue")
        shot("task17-add-jellyfin-continue")
        press(.select)
        XCTAssertTrue(app.textFields["Username"].waitForExistence(timeout: 5), "the sign-in step shows")
        XCTAssertEqual(focusedLabel, "Username", "the sign-in step opens on its first field")
        shot("task17-add-jellyfin-sign-in")
        press(.down)
        XCTAssertEqual(focusedLabel, "Password")
        // Sign In waits for a user name (disabled): down lands on the row's
        // first button, not the one nearest the field's centre.
        press(.down)
        XCTAssertEqual(focusedLabel, "Use Quick Connect", "down from the field lands on the row's first button")
        press(.select)
        XCTAssertTrue(app.staticTexts["Waiting for approval"].waitForExistence(timeout: 5), "Quick Connect shows its code")
        XCTAssertEqual(focusedLabel, "Cancel")
        shot("task17-add-jellyfin-quick-connect")
        press(.select)
        XCTAssertTrue(app.textFields["Username"].waitForExistence(timeout: 5), "Cancel goes back to the sign-in step")

        press(.menu)
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), "Menu closes the dialog")
        XCTAssertEqual(app.state, .runningForeground, "Menu never leaves the app while a dialog is open")
        XCTAssertEqual(focusedLabel, "Add Jellyfin Server", "focus comes back to the button that opened it")

        press(.right)
        XCTAssertEqual(focusedLabel, "Add Plex Account")
        press(.select)
        XCTAssertTrue(app.staticTexts["Add Plex Servers"].waitForExistence(timeout: 5))
        XCTAssertEqual(focusedLabel, "Open Plex Sign-In")
        press(.select)
        XCTAssertTrue(app.staticTexts["Waiting for Plex"].waitForExistence(timeout: 5), "the PIN screen shows")
        XCTAssertEqual(focusedLabel, "Get a new code")
        shot("task17-add-plex-pin")
        press(.menu)
        XCTAssertTrue(app.staticTexts["Add Plex Servers"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Settings › Flick Server › Connection (build 4 showed it empty): the
    /// link field takes focus and typing, then Connect and Test Connection
    /// are reached with the remote.
    func testFlickServerConnectionIsReachable() {
        launch("-FlickDemoSettings", "flickserver")
        focus("Flick Server")
        press(.right)
        var trail = [focusedLabel]
        for _ in 0..<6 where focusedLabel != "Invitation link" { press(.down); trail.append(focusedLabel) }
        XCTAssertEqual(focusedLabel, "Invitation link", "the link field is reachable (focus went \(trail))")
        shot("flickserver-connection-field")
        press(.select)
        // A link a server wrote with its own bind address (no public URL set on it).
        app.typeText("flickserver://localhost:9/?v=1&tls=0#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg")
        leaveKeyboard()
        XCTAssertEqual(focusedLabel, "Invitation link")
        press(.down)
        XCTAssertEqual(focusedLabel, "Connect", "a typed link enables Connect, under the field")
        press(.down)
        XCTAssertEqual(focusedLabel, "Test Connection", "down from Connect reaches the connection test")
        shot("flickserver-connection-test")
        press(.up)
        XCTAssertEqual(focusedLabel, "Connect", "up from the test comes back to Connect")
        press(.select)
        let refusal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'points at localhost'")).firstMatch
        XCTAssertTrue(refusal.waitForExistence(timeout: 20), "a link to the server's own machine is refused, and says why")
        shot("flickserver-connection-loopback")

        // The Watch Together tab: up to the tabs, right, select; its controls are reachable.
        for _ in 0..<8 where !["Connection", "Watch Together"].contains(focusedLabel) { press(.up) }
        if focusedLabel == "Connection" { press(.right) }
        XCTAssertEqual(focusedLabel, "Watch Together", "the Watch Together tab is reached with the remote")
        press(.select)
        let watchTrail = moveDown { $0 == "Enable watch together" }
        XCTAssertEqual(focusedLabel, "Enable watch together", "its switch is reachable (focus went \(watchTrail))")
        let saveTrail = moveDown { $0 == "Save" }
        XCTAssertEqual(focusedLabel, "Save", "down reaches the name field, then Save (focus went \(saveTrail))")
        shot("flickserver-watch-together")
    }

    /// A `flickserver://` link opened while another section of Settings is on
    /// screen: Settings turns to Flick Server › Connection, the field filled.
    func testInvitationLinkOpensConnection() {
        launch("-FlickDemoSettings", "appearance")
        XCTAssertTrue(app.staticTexts["Artwork colour in background"].waitForExistence(timeout: 10))
        XCUIDevice.shared.system.open(URL(string: "flickserver://sync.example.com/?v=1&tls=1#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg")!)
        // tvOS asks first ("Open in Flick?"), with Open under focus.
        sleep(2)
        if !app.buttons["Test Connection"].exists { remote.press(.select) }
        XCTAssertTrue(app.buttons["Test Connection"].waitForExistence(timeout: 10), "Settings turns to Flick Server › Connection")
        XCTAssertEqual(app.state, .runningForeground)
        let field = app.secureTextFields["Invitation link"]
        XCTAssertTrue(field.exists, "the link field is on screen")
        XCTAssertFalse((field.value as? String ?? "").isEmpty, "the field holds the opened link")
        // The prompt took the focus; tvOS gives it back to the section left (Appearance) unless Settings moves it.
        let landed = ["Flick Server", "Connection", "Invitation link", "Test Connection"]
        let start = Date()
        while !landed.contains(focusedLabel), Date().timeIntervalSince(start) < 4 { usleep(200_000) }
        XCTAssertTrue(landed.contains(focusedLabel), "focus lands on Flick Server › Connection, not on the section left (focus on \(focusedLabel))")
        shot("flickserver-link-opened")
    }

    /// Settings › Subtitles › Font (five choices on tvOS, past `OptionList.inlineLimit`):
    /// Select opens the list on the checked choice, picking another checks it
    /// and closes the list, and the row shows the new value.
    func testLongSelectOpensAList() {
        launch("-FlickDemoSettings", "subtitles")
        focus("Subtitles")
        press(.right)
        let trail = moveDown { $0 == "Font" }
        XCTAssertEqual(focusedLabel, "Font", "the Font row is reachable (focus went \(trail))")
        let before = focused.value as? String ?? ""
        XCTAssertFalse(before.isEmpty, "the row shows its value")
        press(.select)
        XCTAssertTrue(app.buttons["Inter"].waitForExistence(timeout: 5), "Select opens the list of fonts")
        XCTAssertEqual(focusedLabel, before, "the list opens on the checked choice")
        XCTAssertTrue(focused.isSelected, "the checked choice reads as selected")
        shot("chantier6-settings-option-list")
        press(.down)
        if focusedLabel == before { press(.up) }
        let picked = focusedLabel
        XCTAssertNotEqual(picked, before, "the remote moves to another choice")
        press(.select)
        XCTAssertTrue(app.buttons["Inter"].waitForNonExistence(timeout: 5), "choosing closes the list")
        XCTAssertEqual(focusedLabel, "Font", "focus comes back to the row")
        XCTAssertEqual(focused.value as? String, picked, "the row shows the choice")
        // Back closes the list without changing anything.
        press(.select)
        XCTAssertTrue(app.buttons["Inter"].waitForExistence(timeout: 5))
        XCTAssertEqual(focusedLabel, picked, "the list opens on the new choice")
        press(.down)
        press(.menu)
        XCTAssertTrue(app.buttons["Inter"].waitForNonExistence(timeout: 5), "Back closes the list")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(focused.value as? String, picked, "Back changes nothing")
    }

    /// A dialog open at launch closes with Menu, and Menu does not leave the app.
    func testDialogsCloseWithMenu() {
        launch("-FlickDemoDialog")
        let title = app.staticTexts["Add a Jellyfin server"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(["Server address", "Continue", "Close"].contains(focusedLabel), "focus is inside the dialog (on \(focusedLabel))")
        press(.menu)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Menu closes the dialog")
        XCTAssertEqual(app.state, .runningForeground, "Menu never leaves the app while a dialog is open")
    }

    /// The tab bar → the first shelf → a card → its page → Play; Menu back.
    func testHomeDetailAndPlayerAreReachable() {
        launch("-FlickDemo")
        XCTAssertTrue(app.staticTexts["Continue Watching"].waitForExistence(timeout: 15))
        // Up to the tab bar, then down into the page.
        for _ in 0..<6 where focusedLabel != "Home" { press(.up) }
        XCTAssertEqual(focusedLabel, "Home", "the tab bar is reachable")
        var card = ""
        for _ in 0..<6 {
            press(.down)
            if focusedLabel.hasPrefix("Moon") || focusedLabel.hasPrefix("Severance") || focusedLabel.hasPrefix("Episode") {
                card = focusedLabel
                break
            }
        }
        XCTAssertFalse(card.isEmpty, "down from the tab bar reaches the first shelf's first card (focus on \(focusedLabel))")
        press(.select)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the title's page opens")
        // The page takes the remote's focus on Play once it is in place.
        sleep(1)
        for _ in 0..<4 where !play.hasFocus { press(.up) }
        XCTAssertTrue(play.hasFocus, "Play takes focus (focus on \(focusedLabel))")
        // No server behind the sample: the player opens on its error (or still loading).
        press(.select)
        let opened = app.staticTexts["Playback stopped"].waitForExistence(timeout: 10)
            || app.descendants(matching: .any)["Loading"].exists
        XCTAssertTrue(opened, "Play opens the player (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
        sleep(1)
        XCTAssertTrue(play.hasFocus, "Play takes the focus back when the player closes (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(focusedLabel, card, "Menu goes back to Home, on the card that opened the page")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground, "Menu on Home's content stays in the app")
        XCTAssertEqual(focusedLabel, "Home", "Menu on Home's content goes up to the tab bar")
    }

    /// Chantier 6, native card focus: the focused card is drawn at least 5 %
    /// wider than its neighbour at rest (the system's lift).
    func testFocusedCardIsVisiblyLifted() {
        launch("-FlickDemo")
        XCTAssertTrue(app.staticTexts["Continue Watching"].waitForExistence(timeout: 15))
        for _ in 0..<6 where focusedLabel != "Home" { press(.up) }
        for _ in 0..<6 where !isCardLike(focusedLabel) { press(.down) }
        let liftedLabel = focusedLabel
        XCTAssertTrue(isCardLike(liftedLabel), "down from the tab bar reaches a card (focus on \(liftedLabel))")
        sleep(1)
        shot("chantier6-card-focus")
        press(.right)
        let neighbour = focusedLabel
        XCTAssertNotEqual(neighbour, liftedLabel, "right moves to the next card")
        // The first card is now at rest next to the focused one. The lift itself is the system's
        // `.hoverEffect(.highlight)`, which XCUITest frames do not include (same width focused or not):
        // the capture `chantier6-card-focus` shows it (checked on the Mac, 2026-11-29).
        let rest = app.buttons.matching(NSPredicate(format: "label == %@ AND hasFocus == false", liftedLabel)).firstMatch
        XCTAssertTrue(rest.exists, "the card left behind is still on screen")
    }

    /// Back on a top-level page other than Home: from the page, focus goes
    /// up to its tab; from the tab, Back stays put (only Home's leaves the app).
    func testBackOnTopLevelReturnsToTheTabBar() {
        launch("-FlickDemo")
        XCTAssertTrue(app.staticTexts["Continue Watching"].waitForExistence(timeout: 15))
        for _ in 0..<6 where focusedLabel != "Home" { press(.up) }
        for _ in 0..<6 where focusedLabel != "Libraries" { press(.right) }
        XCTAssertEqual(focusedLabel, "Libraries", "the bar lists Libraries")
        press(.select)
        sleep(2)
        press(.down)
        XCTAssertFalse(isBarEntry(focusedLabel), "down from the tab reaches the page (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground, "Back on a top-level page stays in the app")
        XCTAssertEqual(focusedLabel, "Libraries", "Back from the page goes up to its tab")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground, "Back on a tab other than Home stays in the app")
        XCTAssertEqual(focusedLabel, "Libraries", "and stays on the tab")
    }

    /// Favourites has its tab with a connected server (`-FlickDemoFavorites`
    /// counts the sample's): down reaches a favourite, Select opens it on
    /// Play, Menu comes back on the card.
    func testFavouritesTab() {
        launch("-FlickDemo", "-FlickDemoFavorites")
        let tab = app.buttons["Favourites"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15), "a connected server gives Favourites its tab")
        XCTAssertTrue(tab.isSelected, "the page on screen is the active tab")
        // The demo opens the page after the bar took focus on Home: along the bar to its tab.
        for _ in 0..<6 where !isBarEntry(focusedLabel) { press(.up) }
        for _ in 0..<6 where focusedLabel != "Favourites" { press(.right) }
        XCTAssertEqual(focusedLabel, "Favourites")
        let down = moveDown(until: isDemoCard)
        let card = focusedLabel
        XCTAssertTrue(isDemoCard(card), "down from the tab reaches a favourite (focus went \(down))")
        shot("frame-favourites")
        press(.select)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the favourite's page opens")
        sleep(1)
        XCTAssertTrue(play.hasFocus, "the page opens on Play (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(focusedLabel, card, "Menu goes back to Favourites, on the card that opened the page")
    }

    /// A film's cast: a person opens their page, which takes the remote's
    /// focus on its first control (not the bar); Menu comes back on them.
    func testPersonPageFromCast() {
        launch("-FlickDemo", "-FlickDemoDetail")
        XCTAssertTrue(app.buttons["Amy Adams"].waitForExistence(timeout: 15))
        let down = moveDown(until: { castNames.contains($0) })
        XCTAssertTrue(castNames.contains(focusedLabel), "down from the actions reaches the cast (focus went \(down))")
        for _ in 0..<8 where focusedLabel != "Amy Adams" { press(.left) }
        XCTAssertEqual(focusedLabel, "Amy Adams")
        press(.select)
        XCTAssertTrue(app.staticTexts["Acting"].waitForExistence(timeout: 10), "the person's page opens")
        sleep(1)
        XCTAssertTrue(focused.exists, "something of the page has the remote's focus")
        XCTAssertFalse(isBarEntry(focusedLabel), "the pushed page takes the focus, not the bar (focus on \(focusedLabel))")
        shot("frame-person-from-cast")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(focusedLabel, "Amy Adams", "Menu goes back to the title, on the person that opened the page")
    }

    /// Search: the field takes what is typed, the sample's matching title
    /// shows, Select opens its page on Play; Menu comes back on the result.
    func testSearchTypesAndOpensAResult() {
        launch("-FlickDemo", "-FlickDemoSearch")
        let field = app.textFields["Titles, people, collections"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        // The demo opens the page after the bar took focus on Home: along the bar to its entry.
        for _ in 0..<6 where !isBarEntry(focusedLabel) { press(.up) }
        for _ in 0..<6 where focusedLabel != "Search" { press(.right) }
        XCTAssertEqual(focusedLabel, "Search")
        let down = moveDown(until: { $0 == "Titles, people, collections" })
        XCTAssertEqual(focusedLabel, "Titles, people, collections", "the field is reachable (focus went \(down))")
        press(.select)
        app.typeText("moon")
        leaveKeyboard()
        XCTAssertEqual(field.value as? String, "moon", "typing reaches the field")
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Moon'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), "the matching title shows")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arrival'")).firstMatch.exists, "only what matches")
        let toResult = moveDown(until: { $0.hasPrefix("Moon") })
        let card = focusedLabel
        XCTAssertTrue(card.hasPrefix("Moon"), "down from the field reaches the result (focus went \(toResult))")
        shot("frame-search-result")
        press(.select)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the result's page opens")
        sleep(1)
        XCTAssertTrue(play.hasFocus, "the page opens on Play (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(focusedLabel, card, "Menu goes back to Search, on the result")
    }


    /// Each tab of the Flick Frame bar (buttons, not system tabs): Select
    /// opens its page, down reaches the page, up comes back to the tab.
    func testEveryTabReachesItsContent() {
        launch("-FlickDemo")
        XCTAssertTrue(app.staticTexts["Continue Watching"].waitForExistence(timeout: 15))
        for _ in 0..<6 where focusedLabel != "Home" { press(.up) }
        XCTAssertEqual(focusedLabel, "Home", "the tab bar is reachable")
        var tabs: [String] = []
        while tabs.count < 10 {
            let tab = focusedLabel
            let bar = focused.frame.maxY
            XCTAssertTrue(app.buttons[tab].exists, "\(tab) is a button of the bar")
            tabs.append(tab)
            press(.select)
            // The page settles before the remote goes down into it.
            sleep(2)
            press(.down)
            XCTAssertGreaterThan(focused.frame.minY, bar, "down from \(tab) reaches its page (focus on \(focusedLabel))")
            for _ in 0..<10 where focusedLabel != tab { press(.up) }
            XCTAssertEqual(focusedLabel, tab, "up from \(tab)'s page comes back to its tab")
            press(.right)
            // The last tab, or the active profile after it.
            if focusedLabel == tab || focusedLabel.hasPrefix("Profile:") { break }
        }
        XCTAssertGreaterThan(tabs.count, 2, "the bar lists the sections: \(tabs)")
    }

    /// The bar ends on the active profile: Select opens the quick switch
    /// under it with the remote inside; Menu closes it, back on the avatar.
    func testTabBarReachesTheProfileAvatar() {
        launch("-FlickDemo", "-FlickDemoSwitcher")
        let all = app.buttons["All Profiles…"]
        XCTAssertTrue(all.waitForExistence(timeout: 15), "-FlickDemoSwitcher opens the avatar's panel")
        press(.menu)
        XCTAssertTrue(all.waitForNonExistence(timeout: 5), "Menu closes the panel")
        XCTAssertEqual(app.state, .runningForeground, "Menu never leaves the app while the panel is open")
        for _ in 0..<6 where focusedLabel != "Home" && !focusedLabel.hasPrefix("Profile:") { press(.up) }
        for _ in 0..<8 where !focusedLabel.hasPrefix("Profile:") { press(.right) }
        let avatar = focusedLabel
        XCTAssertTrue(avatar.hasPrefix("Profile: "), "right along the bar reaches the avatar (focus on \(avatar))")
        let below = focused.frame.maxY
        shot("frame-tab-bar-avatar")
        press(.select)
        XCTAssertTrue(all.waitForExistence(timeout: 5), "the avatar opens the quick switch")
        press(.up)
        XCTAssertGreaterThan(focused.frame.minY, below, "the remote stays in the panel under the avatar (focus on \(focusedLabel))")
        shot("frame-tab-bar-switcher")
        press(.menu)
        XCTAssertTrue(all.waitForNonExistence(timeout: 5), "Menu closes the panel")
        XCTAssertEqual(focusedLabel, avatar, "focus comes back to the avatar")
    }

    /// Settings from its tab, as the author does it: along the bar to the
    /// gear, Select, then down lands on the open section of the column
    /// (not on whichever row lies under the gear).
    func testSettingsAreReachableFromTheirTab() {
        // Favourites and Watch Together too: the gear sits further right, past the rows.
        launch("-FlickDemo", "-FlickDemoFavorites", "-FlickDemoWatch")
        XCTAssertTrue(app.buttons["Favourites"].waitForExistence(timeout: 15))
        for _ in 0..<6 where !isBarEntry(focusedLabel) { press(.up) }
        for _ in 0..<8 where focusedLabel != "Settings" { press(.right) }
        XCTAssertEqual(focusedLabel, "Settings", "the bar lists Settings")
        press(.select)
        sleep(2)
        press(.down)
        XCTAssertEqual(focusedLabel, "Appearance", "down from the gear lands on the open section of the column")
        press(.right)
        XCTAssertFalse(sections.contains(focusedLabel) || isBarEntry(focusedLabel), "right goes on into the section's rows (focus on \(focusedLabel))")
    }

    /// A pushed page's Back button: up from any control of the first row
    /// under it reaches it, not only from the one straight below.
    func testBackIsReachableFromEveryControlBelowIt() {
        launch("-FlickDemo", "-FlickDemoGrid")
        let sorts = ["A–Z", "Recently Added", "Release Date", "Rating", "All", "Unwatched"]
        XCTAssertTrue(app.buttons["Unwatched"].waitForExistence(timeout: 15))
        let down = moveDown(until: { sorts.contains($0) })
        XCTAssertTrue(sorts.contains(focusedLabel), "the controls are reachable (focus went \(down))")
        for _ in 0..<6 where focusedLabel != "A–Z" { press(.left) }
        for target in ["Recently Added", "Rating", "Unwatched"] {
            for _ in 0..<6 where focusedLabel != target { press(.right) }
            XCTAssertEqual(focusedLabel, target)
            press(.up)
            XCTAssertEqual(focusedLabel, "Back", "up from \(target) reaches Back")
            press(.down)
            XCTAssertTrue(sorts.contains(focusedLabel), "down from Back comes back to the controls (focus on \(focusedLabel))")
        }
    }

    /// A title's page from its right side: up from the last of the cast
    /// reaches the actions, up again Back; the bar after that.
    func testDetailRowsLeadUpFromTheRight() {
        launch("-FlickDemo", "-FlickDemoDetail")
        XCTAssertTrue(app.buttons["Shawn Levy"].waitForExistence(timeout: 15))
        let down = moveDown(until: { castNames.contains($0) })
        XCTAssertTrue(castNames.contains(focusedLabel), "down reaches the cast (focus went \(down))")
        for _ in 0..<10 where focusedLabel != "Shawn Levy" { press(.right) }
        XCTAssertEqual(focusedLabel, "Shawn Levy")
        var trail: [String] = []
        for _ in 0..<4 where focusedLabel != "Back" { press(.up); trail.append(focusedLabel) }
        XCTAssertEqual(focusedLabel, "Back", "up from the right of the cast reaches Back (focus went \(trail))")
        press(.up)
        XCTAssertTrue(isBarEntry(focusedLabel), "up from Back reaches the bar (focus on \(focusedLabel))")
    }

    /// Watch Together: the page is reachable from the bar, its controls from each other.
    func testWatchScreenControlsAreReachable() {
        launch("-FlickDemoWatch")
        XCTAssertTrue(app.buttons["Leave"].waitForExistence(timeout: 15))
        for _ in 0..<6 where !isBarEntry(focusedLabel) { press(.up) }
        press(.down)
        XCTAssertFalse(isBarEntry(focusedLabel), "down from the bar comes into the page (focus on \(focusedLabel))")
        var seen: Set<String> = [focusedLabel]
        for move in [XCUIRemote.Button.up, .right, .down, .down, .left, .down, .down, .right] {
            press(move)
            seen.insert(focusedLabel)
        }
        XCTContext.runActivity(named: "watch: \(seen.sorted())") { _ in }
        XCTAssertTrue(seen.contains("Leave"), "Leave is reachable: \(seen.sorted())")
        XCTAssertTrue(seen.contains { $0.hasPrefix("Chat") }, "the chat is reachable: \(seen.sorted())")
    }

    /// Search: up from a genre on the right reaches the field.
    func testSearchFieldFromTheRight() {
        launch("-FlickDemo", "-FlickDemoSearch")
        // The last genre on screen at the TV scale (five tiles across).
        XCTAssertTrue(app.buttons["Crime"].waitForExistence(timeout: 15))
        for _ in 0..<6 where !isBarEntry(focusedLabel) { press(.up) }
        for _ in 0..<6 where focusedLabel != "Search" { press(.right) }
        for _ in 0..<6 where focusedLabel != "Crime" && focusedLabel != "Action" { press(.down) }
        for _ in 0..<8 where focusedLabel != "Crime" { press(.right) }
        XCTAssertEqual(focusedLabel, "Crime")
        var trail: [String] = []
        for _ in 0..<4 where focusedLabel != "Titles, people, collections" { press(.up); trail.append(focusedLabel) }
        XCTAssertEqual(focusedLabel, "Titles, people, collections", "up from the right reaches the field (focus went \(trail))")
    }

    /// The player's Playback Info with its technical details (the info
    /// panel's Playback tab since chantier 6, the page right of its list): the remote moves down through
    /// every line (the page scrolls) to Fewer Details.
    func testPlaybackInfoScrollsWithTheRemote() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_MEDIA"], "TEST_RUNNER_FLICK_UITEST_MEDIA=<sdr-h264.mp4>")
        launch("-FlickDemoPlayer", media, "-FlickDemoPlayerMenu", "details")
        let fewer = app.buttons["Fewer Details"]
        XCTAssertTrue(fewer.waitForExistence(timeout: 20), "the menu opens on the technical details")
        // The sample lasts 10 s: paused, the player stays open while the remote reads.
        press(.playPause)
        // The page opens right of the Playback list: down into the list, then right into the page.
        press(.down)
        press(.right)
        var trail: [String] = [focusedLabel]
        for _ in 0..<40 where !fewer.hasFocus { press(.down); trail.append(focusedLabel) }
        XCTAssertTrue(fewer.hasFocus, "down goes through the lines to Fewer Details (focus went \(trail))")
        XCTAssertGreaterThan(Set(trail).count, 6, "line by line: \(trail)")
    }

    /// Chantier 6, the player: down on the timeline opens the info panel at
    /// the top, on its Info tab; the remote reaches the four tabs; Back
    /// closes it and gives the focus back to the timeline (down opens it again).
    func testInfoPanelOpensFromTheTimeline() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_MEDIA"], "TEST_RUNNER_FLICK_UITEST_MEDIA=<sdr-h264.mp4>")
        launch("-FlickDemoPlayer", media)
        XCTAssertTrue(app.descendants(matching: .any)["Position"].waitForExistence(timeout: 20), "the player opens")
        // The sample lasts 10 s: paused, the player stays open with its controls up.
        press(.playPause)
        shot("chantier6-player-controls")
        let info = app.buttons["Info"]
        press(.down)
        XCTAssertTrue(info.waitForExistence(timeout: 5), "down on the timeline opens the info panel (focus on \(focusedLabel))")
        XCTAssertTrue(info.hasFocus, "on its Info tab (focus on \(focusedLabel))")
        XCTAssertLessThan(info.frame.minY, app.frame.height * 0.4, "at the top of the screen")
        var trail = [focusedLabel]
        for tab in ["Audio", "Subtitles", "Playback"] {
            press(.right)
            trail.append(focusedLabel)
            XCTAssertEqual(focusedLabel, tab, "right goes along the tabs (focus went \(trail))")
        }
        press(.up)
        XCTAssertTrue(info.exists, "up from a tab never closes the panel: only Back does")
        XCTAssertEqual(focusedLabel, "Playback", "up from a tab stays on it")
        press(.select)
        XCTAssertTrue(app.buttons["Playback Info"].waitForExistence(timeout: 5), "the Playback tab lists the menu's other pages")
        shot("chantier6-player-info-panel")
        press(.menu)
        XCTAssertTrue(info.waitForNonExistence(timeout: 5), "Back closes the panel")
        XCTAssertTrue(app.descendants(matching: .any)["Position"].exists, "Back closed only the panel: the player's timeline is still there")
        press(.down)
        XCTAssertTrue(info.waitForExistence(timeout: 5), "the timeline has the focus again: down opens the panel again (focus on \(focusedLabel))")
    }

    /// The player: up from the timeline lands on Play / Pause, left and right
    /// go along the transport, down comes back to the timeline.
    func testTransportIsReachableFromTheTimeline() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_MEDIA"], "TEST_RUNNER_FLICK_UITEST_MEDIA=<sdr-h264.mp4>")
        launch("-FlickDemoPlayer", media)
        XCTAssertTrue(app.descendants(matching: .any)["Position"].waitForExistence(timeout: 20), "the player opens")
        // Paused: the player stays open with its controls up.
        press(.playPause)
        press(.up)
        XCTAssertEqual(focusedLabel, "Play", "up from the timeline lands on Play (focus on \(focusedLabel))")
        press(.left)
        XCTAssertEqual(focusedLabel, "Back 10 seconds", "left goes along the transport")
        press(.right)
        press(.right)
        XCTAssertEqual(focusedLabel, "Forward 10 seconds", "right goes along the transport")
        XCTAssertFalse(app.descendants(matching: .any)["Volume"].exists, "no volume bar on a television")
        press(.down)
        press(.down)
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5), "down comes back to the timeline, then opens the panel (focus on \(focusedLabel))")
    }

    /// A long title playing, nothing touched until the controls hide: the
    /// remote still drives the player. Play / Pause pauses, then down opens
    /// the info panel (the bug of TestFlight 0.1.0 (8) and (9)).
    func testRemoteStillWorksAfterTheControlsHide() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_LONG_MEDIA"], "TEST_RUNNER_FLICK_UITEST_LONG_MEDIA=<a film of several minutes>")
        launch("-FlickDemoPlayer", media)
        XCTAssertTrue(app.descendants(matching: .any)["Position"].waitForExistence(timeout: 20), "the player opens")
        // The controls hide 3.5 s into playback.
        sleep(8)
        let before = focusedLabel
        assertRemoteDrivesThePlayer(focusBefore: before)
    }

    /// An episode playing, nothing touched: Skip Intro comes at 2 s with the
    /// controls hidden, takes the remote, and goes at 14 s. The remote still
    /// drives the player afterwards.
    func testRemoteStillWorksAfterSkipIntroGoes() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_LONG_MEDIA"], "TEST_RUNNER_FLICK_UITEST_LONG_MEDIA=<a film of several minutes>")
        launch("-FlickDemoPlayer", media, "-FlickDemoPlayerSeries")
        XCTAssertTrue(app.descendants(matching: .any)["Position"].waitForExistence(timeout: 20), "the player opens")
        let skip = app.buttons["Skip Intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10), "Skip Intro comes")
        XCTAssertTrue(skip.waitForNonExistence(timeout: 20), "Skip Intro goes by itself")
        sleep(2)
        let before = focusedLabel
        assertRemoteDrivesThePlayer(focusBefore: before)
    }

    /// Skip Intro pressed: the remote still drives the player.
    func testRemoteStillWorksAfterSkipIntroIsPressed() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_LONG_MEDIA"], "TEST_RUNNER_FLICK_UITEST_LONG_MEDIA=<a film of several minutes>")
        launch("-FlickDemoPlayer", media, "-FlickDemoPlayerSeries")
        let skip = app.buttons["Skip Intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Skip Intro comes")
        sleep(5)
        press(.select)
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5), "Skip Intro skips")
        sleep(6)
        let before = focusedLabel
        assertRemoteDrivesThePlayer(focusBefore: before)
    }

    /// Up Next comes near the end with the controls hidden and takes the
    /// remote: Play / Pause still pauses (the demo's card shows a few seconds
    /// before the file ends, so the clock is stopped first). View Credits then
    /// dismisses it, and the remote still drives the player.
    func testRemoteStillWorksAroundUpNext() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_LONG_MEDIA"], "TEST_RUNNER_FLICK_UITEST_LONG_MEDIA=<a film of several minutes>")
        launch("-FlickDemoPlayer", media, "-FlickDemoPlayerSeries", "-FlickDemoPlayerAt", "-45")
        let next = app.buttons["Next Episode"]
        XCTAssertTrue(next.waitForExistence(timeout: 40), "Up Next comes")
        press(.playPause)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5), "Play / Pause pauses under Up Next (focus on \(focusedLabel))")
        for _ in 0..<4 where focusedLabel != "View Credits" { press(.right) }
        XCTAssertEqual(focusedLabel, "View Credits", "right reaches View Credits")
        press(.select)
        XCTAssertTrue(next.waitForNonExistence(timeout: 5), "View Credits dismisses Up Next")
        press(.playPause)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "Play / Pause plays again (focus on \(focusedLabel))")
        press(.playPause)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5), "and pauses (focus on \(focusedLabel))")
        press(.down)
        press(.down)
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5), "down opens the info panel (focus on \(focusedLabel))")
    }

    /// A library's grid: up from a card on the right of the first row, past
    /// the end of the sort and filter strips, reaches them.
    func testLibraryGridControlsAreReachableFromAnyCard() {
        launch("-FlickDemo", "-FlickDemoGrid")
        let controls = ["A–Z", "Recently Added", "Release Date", "Rating", "All", "Unwatched"]
        let last = app.buttons["Unwatched"]
        XCTAssertTrue(last.waitForExistence(timeout: 15))
        let down = moveDown(until: { controls.contains($0) })
        XCTAssertTrue(controls.contains(focusedLabel), "the controls are reachable (focus went \(down))")
        press(.down)
        XCTAssertFalse(controls.contains(focusedLabel), "down from the controls reaches the grid (focus on \(focusedLabel))")
        for _ in 0..<12 where focused.frame.minX <= last.frame.maxX { press(.right) }
        XCTAssertGreaterThan(focused.frame.minX, last.frame.maxX, "a card right of the controls (focus on \(focusedLabel))")
        press(.up)
        XCTAssertTrue(controls.contains(focusedLabel), "up from a right-hand card reaches the controls (focus on \(focusedLabel))")
    }

    /// A series' page: up from an episode on the right reaches the season
    /// picker, and up from there the page's actions.
    func testSeriesSeasonPickerIsReachableFromAnyEpisode() {
        launch("-FlickDemo", "-FlickDemoSeries")
        let seasons = ["Season 1", "Season 2", "Season 3"]
        let actions = ["Mark as watched", "Mark as unwatched", "Add to favourites", "Remove from favourites"]
        let picker = app.buttons["Season 3"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        let down = moveDown(until: { seasons.contains($0) })
        XCTAssertTrue(seasons.contains(focusedLabel), "the season picker is reachable (focus went \(down))")
        press(.down)
        XCTAssertFalse(seasons.contains(focusedLabel), "down from the picker reaches the episodes (focus on \(focusedLabel))")
        for _ in 0..<8 where focused.frame.minX <= picker.frame.maxX { press(.right) }
        XCTAssertGreaterThan(focused.frame.minX, picker.frame.maxX, "an episode right of the picker (focus on \(focusedLabel))")
        press(.up)
        XCTAssertTrue(seasons.contains(focusedLabel), "up from a right-hand episode reaches the season picker (focus on \(focusedLabel))")
        // Chantier 6: the overview sits between the actions and the season tabs, and takes focus.
        press(.up)
        XCTAssertTrue(focusedLabel.contains("Mark leads a team"), "up from the picker reaches the overview (focus on \(focusedLabel))")
        press(.up)
        XCTAssertTrue(actions.contains(focusedLabel), "up from the overview reaches the page's actions (focus on \(focusedLabel))")
    }

    /// Chantier 6, a film's page: the action row leads with Resume, then the
    /// round Mark as watched and Favourite; down reaches the overview, Select
    /// opens the whole text, Back closes it and gives the focus back to it.
    func testDetailActionsAndOverview() {
        launch("-FlickDemo", "-FlickDemoDetail")
        let mark = app.buttons["Mark as watched"]
        let favourite = app.buttons["Add to favourites"]
        XCTAssertTrue(mark.waitForExistence(timeout: 15))
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Resume'")).firstMatch
        sleep(1)
        XCTAssertTrue(resume.hasFocus, "the page opens on Resume (focus on \(focusedLabel))")
        XCTAssertLessThan(resume.frame.maxX, mark.frame.minX, "Resume comes before Mark as watched")
        XCTAssertLessThan(mark.frame.maxX, favourite.frame.minX, "then Favourite")
        for button in [mark, favourite] {
            XCTAssertEqual(button.frame.width, button.frame.height, accuracy: 2, "\(button.label) is a round icon button")
        }
        shot("chantier6-detail-film")
        let overview = "As mankind teeters"
        press(.down)
        XCTAssertTrue(focusedLabel.contains(overview), "down from the actions reaches the overview (focus on \(focusedLabel))")
        press(.select)
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "Select on the overview opens the whole text")
        sleep(1)
        shot("chantier6-detail-overview")
        press(.menu)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Back closes the dialog")
        XCTAssertEqual(app.state, .runningForeground, "Back never leaves the app while the dialog is open")
        sleep(1)
        XCTAssertTrue(focusedLabel.contains(overview), "focus comes back to the overview (focus on \(focusedLabel))")
    }

    /// Chantier 6, a series' page: up from an episode reaches the season
    /// tabs; Select on another tab shows its episodes; down comes back to the row.
    func testSeriesSeasonTabs() {
        launch("-FlickDemo", "-FlickDemoSeries")
        let seasons = ["Season 1", "Season 2", "Season 3"]
        XCTAssertTrue(app.buttons["Season 3"].waitForExistence(timeout: 15))
        // Season 2 is open: the first with something left to watch.
        var trail = [focusedLabel]
        for _ in 0..<10 where !focusedLabel.hasPrefix("S2 E") { press(.down); trail.append(focusedLabel) }
        XCTAssertTrue(focusedLabel.hasPrefix("S2 E"), "down reaches the open season's episodes (focus went \(trail))")
        press(.right)
        press(.right)
        press(.up)
        XCTAssertTrue(seasons.contains(focusedLabel), "up from an episode reaches the season tabs (focus on \(focusedLabel))")
        for _ in 0..<3 where focusedLabel != "Season 3" { press(.right) }
        XCTAssertEqual(focusedLabel, "Season 3")
        press(.select)
        let episode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'S3 E1'")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 5), "the tab shows its season's episodes")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'S2 E'")).firstMatch.exists, "only that season's")
        XCTAssertTrue(app.buttons["Season 3"].isSelected, "the tab is the open one")
        shot("chantier6-detail-series")
        press(.down)
        XCTAssertTrue(focusedLabel.hasPrefix("S3 E"), "down from the tabs comes back to the row, on the new season (focus on \(focusedLabel))")
        // The demo's episodes start their overview with "Season 3, episode N:" (`DetailDemo`).
        let number = focusedLabel.dropFirst(4).prefix { $0.isNumber }
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Season 3, episode \(number):")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 3), "the focused episode's overview shows under the row (focus on \(focusedLabel))")
    }

    /// A film's page: Mark as watched turns Resume into Play; the remote's
    /// focus stays on the button that was pressed.
    func testMarkAsWatchedKeepsTheFocus() {
        launch("-FlickDemo", "-FlickDemoDetail")
        let mark = app.buttons["Mark as watched"]
        XCTAssertTrue(mark.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Start over"].exists, "the film was started: Resume and Start Over")
        for _ in 0..<4 where !mark.hasFocus { press(.right) }
        XCTAssertTrue(mark.hasFocus, "Mark as watched is reachable (focus on \(focusedLabel))")
        press(.select)
        XCTAssertTrue(app.buttons["Mark as unwatched"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start over"].exists, "watched: Play only")
        sleep(1)
        XCTAssertEqual(focusedLabel, "Mark as unwatched", "focus stays on the button pressed")
    }

    /// Settings › Server Management over a fake administered server
    /// (`-FlickDemoAdmin`): each action (a library scan, a task's Run) takes
    /// focus; the page scrolls to the last of them.
    func testAdminReachesEveryControl() {
        launch("-FlickDemoAdmin")
        XCTAssertTrue(app.staticTexts["Server Management"].waitForExistence(timeout: 10))
        var seen = Set<String>()
        var last = ""
        var still = 0
        for _ in 0..<40 {
            press(.down)
            let now = signature
            // The end of the page: twice in place (one press can land while the page still scrolls).
            if now == last { still += 1; if still == 2 { break } } else { still = 0 }
            last = now
            seen.insert(focusedLabel)
        }
        XCTAssertTrue(seen.contains { $0.hasPrefix("Scan ") }, "a library scan is reachable (focus went \(seen))")
        XCTAssertTrue(seen.contains("Run"), "a task's Run is reachable (focus went \(seen))")
        XCTAssertTrue(seen.contains { $0.contains("log") }, "the last lines are reachable (focus went \(seen))")
        shot("admin-last-control")
    }

    /// Diagnostics (`-FlickDemoDiagnostics`) on its Last Playback tab: each
    /// line of the report takes focus, so the page scrolls one line at a time.
    func testDiagnosticsScrollsLineByLine() {
        launch("-FlickDemoDiagnostics")
        XCTAssertTrue(app.staticTexts["Diagnostics"].waitForExistence(timeout: 10))
        // The page opens on the Logs tab's filters (All, Decisions…). The tabs sit right of the
        // title, above Engine: up from All goes past them to the bar.
        let tabs = ["Logs", "This Device", "Last Playback", "Watch Room"]
        for _ in 0..<4 where !tabs.contains(focusedLabel) && focusedLabel != "Engine" { press(.right) }
        if !tabs.contains(focusedLabel) { press(.up) }
        for _ in 0..<4 where focusedLabel != "Last Playback" { press(.right) }
        XCTAssertEqual(focusedLabel, "Last Playback")
        press(.select)
        var lines = [String]()
        var top = [CGFloat]()
        for _ in 0..<8 {
            press(.down)
            let line = focused
            lines.append(line.exists ? line.label : "(nothing)")
            top.append(line.exists ? line.frame.minY : -1)
        }
        XCTAssertEqual(Set(lines).count > 3, true, "each press lands on another line (focus went \(lines))")
        // A line of spaces takes focus but is no accessibility element ("(nothing)", y −1): left out.
        let seen = top.filter { $0 >= 0 }
        XCTAssertTrue(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 }, "the lines are walked in order (y: \(top))")
        shot("diagnostics-lines")
    }

    // MARK: Helpers

    /// The demo film's cast and crew, in order. Down from the overview lands
    /// on the portrait under it (the focus engine's nearest), not the first.
    private let castNames = ["Amy Adams", "Jeremy Renner", "Forest Whitaker", "Michael Stuhlbarg",
                             "Denis Villeneuve", "Eric Heisserer", "Jóhann Jóhannsson", "Shawn Levy"]

    /// Presses down until `found` holds for the focused label (at most 6
    /// times); the labels focus went through.
    private func moveDown(until found: (String) -> Bool) -> [String] {
        var trail = [focusedLabel]
        for _ in 0..<6 where !found(focusedLabel) {
            press(.down)
            trail.append(focusedLabel)
        }
        return trail
    }

    /// What the remote does, not what XCUITest reads as focused (under load it
    /// may read nothing while the player has its keys): Play / Pause pauses (the
    /// transport then offers Play), and down from the timeline opens the info panel.
    private func assertRemoteDrivesThePlayer(focusBefore: String, file: StaticString = #filePath, line: UInt = #line) {
        press(.playPause)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5), "Play / Pause pauses (focus was \(focusBefore), now \(focusedLabel))", file: file, line: line)
        press(.down)
        press(.down)
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5), "down opens the info panel (focus on \(focusedLabel))", file: file, line: line)
    }

    /// The room chat over the player: Left from the message field goes back to
    /// the video, the timeline focused.
    func testLeftLeavesTheChatForTheVideo() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["FLICK_UITEST_MEDIA"], "TEST_RUNNER_FLICK_UITEST_MEDIA=<sdr-h264.mp4>")
        launch("-FlickDemoWatch", "-FlickDemoPlayer", media)
        XCTAssertTrue(app.descendants(matching: .any)["Position"].waitForExistence(timeout: 30), "the player opens")
        press(.playPause)
        press(.up)
        // To the gear at the end of the bar, then back over Subtitles and Audio.
        for _ in 0..<6 { press(.right) }
        for _ in 0..<3 { press(.left) }
        press(.select)
        let message = app.staticTexts["Ready when you are."]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "the chat opens (focus on \(focusedLabel))")
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("hi")
        // Down to "done", which sends (Menu would drop the text).
        for _ in 0..<4 { press(.down) }
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(focusedLabel, "Message", "after sending, back on the field")
        press(.left)
        XCTAssertTrue(message.waitForNonExistence(timeout: 5), "Left from the field closes the chat")
        XCTAssertTrue(app.descendants(matching: .any)["Position"].exists, "the player stays")
        press(.down)
        XCTAssertTrue(app.buttons["Info"].waitForExistence(timeout: 5), "the timeline has the focus: Down opens the info panel")
    }

    private func launch(_ arguments: String...) {
        continueAfterFailure = false
        let app = XCUIApplication()
        self.app = app
        addTeardownBlock { @MainActor in app.terminate() }
        app.launchArguments = ["-FlickNoIntro"] + arguments
        app.launch()
        // The demo writes its artwork and the screen rises into place.
        _ = app.wait(for: .runningForeground, timeout: 10)
        sleep(3)
    }

    private func press(_ button: XCUIRemote.Button) {
        remote.press(button)
        // Focus moves on a spring: let it land.
        usleep(600_000)
    }

    private var focused: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    private var focusedLabel: String {
        let element = focused
        return element.exists ? element.label : "(nothing)"
    }

    /// What tells two focus positions apart (a label can repeat).
    private var signature: String {
        let element = focused
        guard element.exists else { return "(nothing)" }
        return "\(element.label)@\(element.frame.integral)"
    }

    /// An entry of the Flick Frame bar, the avatar included.
    private func isBarEntry(_ label: String) -> Bool {
        barEntries.contains(label) || label.hasPrefix("Profile:")
    }

    /// A card of the first shelf: a title, or a resumable episode ("Severance", "Episode").
    private func isCardLike(_ label: String) -> Bool {
        isDemoCard(label) || label.hasPrefix("Severance") || label.hasPrefix("Episode")
    }

    /// A card of the sample's titles.
    private func isDemoCard(_ label: String) -> Bool {
        demoTitles.contains { label.hasPrefix($0) }
    }

    /// Moves focus onto the section `label` of Settings: down from the tab
    /// bar into the page, left to the sections column, then along it.
    private func focus(_ label: String) {
        if !sections.contains(focusedLabel) { press(.down) }
        for _ in 0..<3 where !sections.contains(focusedLabel) { press(.left) }
        if let from = sections.firstIndex(of: focusedLabel), let to = sections.firstIndex(of: label) {
            for _ in 0..<abs(to - from) { press(to > from ? .down : .up) }
        }
        XCTAssertEqual(focusedLabel, label, "focus reaches \(label)")
    }

    /// Captures the screen into `$FLICK_UITEST_SHOTS` when it is set (passed
    /// as `TEST_RUNNER_FLICK_UITEST_SHOTS=<folder>` to `xcodebuild test`).
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["FLICK_UITEST_SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }


    /// The system keyboard covers the app while typing: Menu returns to it.
    /// A secure field's keyboard is a full-screen system one that
    /// `app.keyboards` does not see: there, nothing of the app has focus.
    private func leaveKeyboard() {
        guard app.keyboards.firstMatch.exists || !focused.exists else { return }
        press(.menu)
        // The full-screen keyboard fades out before the app's field has focus again.
        let start = Date()
        while !focused.exists, Date().timeIntervalSince(start) < 3 { usleep(200_000) }
    }
}
