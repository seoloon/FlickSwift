import XCTest

/// The Siri Remote alone reaches every screen (Task 17). Each test starts the
/// app on a debug demo (`-FlickDemo…`): no server, no network, nothing of the
/// person's own settings. Run with the `FlickTVUITests` scheme on a tvOS
/// simulator (HANDOFF §4).
@MainActor
final class RemoteNavigationTests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    /// The sections of Settings, in their order (`SettingsSection`).
    private let sections = ["Appearance", "Playback", "Audio", "Video & HDR", "Subtitles", "Servers", "Metadata",
                            "Profiles", "Network & Cache", "Controls", "Notifications & Privacy", "Advanced"]

    // MARK: Tests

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
        // Sign In waits for a user name (disabled): down skips it.
        press(.down)
        XCTAssertEqual(focusedLabel, "Use Quick Connect")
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
        for _ in 0..<4 where !play.hasFocus { press(.up) }
        XCTAssertTrue(play.hasFocus, "Play takes focus (focus on \(focusedLabel))")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(focusedLabel, card, "Menu goes back to Home, on the card that opened the page")
        press(.menu)
        XCTAssertEqual(app.state, .runningForeground, "Menu on Home's content stays in the app")
        XCTAssertEqual(focusedLabel, "Home", "Menu on Home's content goes up to the tab bar")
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
        press(.up)
        XCTAssertTrue(actions.contains(focusedLabel), "up from the picker reaches the page's actions (focus on \(focusedLabel))")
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

    // MARK: Helpers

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

    private func launch(_ arguments: String...) {
        continueAfterFailure = false
        let app = XCUIApplication()
        self.app = app
        addTeardownBlock { @MainActor in app.terminate() }
        app.launchArguments = arguments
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
    private func leaveKeyboard() {
        if app.keyboards.firstMatch.exists { press(.menu) }
    }
}
