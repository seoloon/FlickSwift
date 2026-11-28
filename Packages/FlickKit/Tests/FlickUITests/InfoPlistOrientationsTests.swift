import Testing
import Foundation
@testable import FlickUI

// M2: the orientations outside the player come from the bundle's
// Info.plist (the device's key first), not from the code.

@Suite struct InfoPlistOrientationsTests {
    private let info: [String: Any] = [
        "UISupportedInterfaceOrientations~iphone": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft"],
        "UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown"],
    ]

    @Test func theDevicesKeyWins() {
        #expect(InfoPlistOrientations.names(info, pad: false) == ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft"])
        #expect(InfoPlistOrientations.names(info, pad: true) == ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown"])
    }

    @Test func theGenericKeyOtherwiseThenNothing() {
        let generic: [String: Any] = ["UISupportedInterfaceOrientations": ["UIInterfaceOrientationLandscapeRight"]]
        #expect(InfoPlistOrientations.names(generic, pad: true) == ["UIInterfaceOrientationLandscapeRight"])
        #expect(InfoPlistOrientations.names([:], pad: false) == nil)
        #expect(InfoPlistOrientations.names(["UISupportedInterfaceOrientations~iphone": [String]()], pad: false) == nil)
    }
}

/// D-C5-10: without this, `OSLogStore` never returns Flick's debug messages.
@Suite struct InfoPlistLogTests {
    @Test func infoPlistKeepsDebugLogsInMemory() throws {
        // .../Packages/FlickKit/Tests/FlickUITests/<this file> -> repository root
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appending(path: "FlickSwift/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let prefs = try #require(plist["OSLogPreferences"] as? [String: Any])
        let flick = try #require(prefs["com.seoloon.flick"] as? [String: Any])
        let level = (((flick["DEFAULT-OPTIONS"] as? [String: Any])?["Level"]) as? [String: Any])?["Enable"] as? String
        #expect(level == "Debug")
    }
}
