import Testing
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
