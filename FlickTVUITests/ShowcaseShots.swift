import XCTest

/// The App Store screenshots of the showcase catalogue (spec
/// `2026-11-28-showcase-media-and-screenshots.md` §5), one per screen, with
/// the remote's focus where a person would have it. Skipped unless
/// `TEST_RUNNER_FLICK_SHOWCASE=<absolute folder>` and
/// `TEST_RUNNER_FLICK_UITEST_SHOTS=<folder>` are set.
@MainActor
final class ShowcaseShots: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    private func env(_ key: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[key], "set TEST_RUNNER_\(key)")
    }

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["FLICK_SHOWCASE"] != nil else { throw XCTSkip("no showcase folder") }
    }

    func test01Home() throws {
        try launch("-FlickDemo")
        toBar("Home")
        press(.down)
        // The carousel holds still (`-FlickShowcase`); paging it with left / right past its buttons
        // must end on Sintel, the spec's first slide, with the focus on Play.
        let featured = app.otherElements["Featured"]
        var trail = [focusedLabel]
        for _ in 0..<12 where !featured.staticTexts["Sintel"].exists { press(.right); trail.append(focusedLabel) }
        XCTAssertTrue(featured.staticTexts["Sintel"].exists, "the carousel shows Sintel (focus went \(trail))")
        for _ in 0..<2 where !(focusedLabel.hasPrefix("Play") || focusedLabel.hasPrefix("Resume")) { press(.left); trail.append(focusedLabel) }
        XCTAssertTrue(featured.staticTexts["Sintel"].exists, "still Sintel (focus went \(trail))")
        XCTAssertTrue(focusedLabel.hasPrefix("Play") || focusedLabel.hasPrefix("Resume"), "focus on the hero's Play (focus went \(trail))")
        try shot("01-home")
    }

    func test02Detail() throws {
        try launch("-FlickDemo", "-FlickDemoDetail")
        try shot("02-detail")
    }

    func test03Series() throws {
        try launch("-FlickDemo", "-FlickDemoSeries")
        // The episodes come after the page: without them, down goes straight to the cast.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'S1 E1'")).firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        var trail = [focusedLabel]
        for _ in 0..<6 where !focusedLabel.hasPrefix("S1 E") { press(.down); trail.append(focusedLabel) }
        // Down from the overview lands on the episode under it: left to the first.
        for _ in 0..<3 where !focusedLabel.contains("Llama Drama") { press(.left); trail.append(focusedLabel) }
        XCTAssertTrue(focusedLabel.contains("Llama Drama"), "focus on the first episode (focus went \(trail))")
        sleep(2)
        try shot("03-series")
    }

    func test04Player() throws {
        try launch("-FlickDemoPlayer", "-FlickDemoPlayerAt", "300")
        press(.playPause)
        sleep(2)
        try shot("04-player")
    }

    func test05PlayerSubtitles() throws {
        try launch("-FlickDemoPlayer", "-FlickDemoPlayerAt", "300", "-FlickDemoPlayerMenu", "subtitles")
        press(.playPause)
        sleep(2)
        try shot("05-player-subtitles")
    }

    func test06Watch() throws {
        try launch("-FlickDemoWatch")
        try shot("06-watch")
    }

    func test08Search() throws {
        try launch("-FlickDemo", "-FlickDemoSearchResults", "s")
        toBar("Search")
        for _ in 0..<4 where !isResult(focusedLabel) { press(.down) }
        XCTAssertTrue(isResult(focusedLabel), "focus on a result (on \(focusedLabel))")
        try shot("08-search")
    }

    func test09Profiles() throws {
        try launch("-FlickDemoProfiles")
        try shot("09-profiles")
    }

    func test10Settings() throws {
        try launch("-FlickDemoSettings", "playback")
        // The page opens with the focus on the column's first entry: down to the open section.
        for _ in 0..<3 where focusedLabel != "Playback" { press(.down) }
        XCTAssertEqual(focusedLabel, "Playback")
        try shot("10-settings")
    }

    // MARK: Helpers

    private func isResult(_ label: String) -> Bool {
        ["Sintel", "Tears of Steel", "Spring", "Sprite Fright", "Cosmos", "Glass Half", "Elephants", "Caminandes", "Coffee"].contains { label.hasPrefix($0) }
    }

    private func launch(_ arguments: String...) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        self.app = app
        addTeardownBlock { @MainActor in app.terminate() }
        app.launchArguments = ["-FlickNoIntro", "-FlickShowcase", try env("FLICK_SHOWCASE")] + arguments
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 10)
        // The catalogue's pictures go into the cache, then the screen rises into place.
        sleep(8)
    }

    /// Up to the bar, then along it to `tab`.
    private func toBar(_ tab: String) {
        for _ in 0..<6 where !barEntries.contains(focusedLabel) { press(.up) }
        for _ in 0..<6 where focusedLabel != tab { press(barEntries.firstIndex(of: focusedLabel) ?? 0 < barEntries.firstIndex(of: tab) ?? 0 ? .right : .left) }
        XCTAssertEqual(focusedLabel, tab)
    }

    private let barEntries = ["Home", "Libraries", "Watch Together", "Search", "Settings"]

    private func press(_ button: XCUIRemote.Button) {
        remote.press(button)
        usleep(700_000)
    }

    private var focusedLabel: String {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return element.exists ? element.label : "(nothing)"
    }

    private func shot(_ name: String) throws {
        // The focus settles and the artwork fades in.
        sleep(2)
        let url = URL(fileURLWithPath: try env("FLICK_UITEST_SHOTS")).appendingPathComponent("\(name).png")
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
