import Foundation
import Testing
import FlickCore
@testable import FlickCapabilities
#if os(macOS)
import AppKit
#endif

// The 3 `#[test]` of `DESK/crates/capabilities/src/macos/mod.rs`. The `tao`
// monitor-name test is adapted: ids are now `CGDirectDisplayID`s.

@Test func headroomAboveOneMeansActiveEDR() {
    #expect(DisplayProbe.hdrStateFromEDRHeadroom(4.0) == .active(maxLuminance: nil, minLuminance: nil, maxFullFrameLuminance: nil))
}

@Test func headroomAtOneMeansSupportedButOff() {
    #expect(DisplayProbe.hdrStateFromEDRHeadroom(1.0) == .supportedButOff)
    // iOS / tvOS: no headroom and AVPlayer says no HDR display at all.
    #expect(DisplayProbe.hdrStateFromEDRHeadroom(1.0, eligibleForHDRPlayback: false) == .unsupported)
    #expect(DisplayProbe.hdrStateFromEDRHeadroom(1.0, eligibleForHDRPlayback: true) == .supportedButOff)
}

#if os(macOS)
@MainActor @Test func screenIDsAreDisplayIDs() {
    var notes: [String] = []
    let displays = DisplayProbe.probe(notes: &notes)
    // Headless CI has no screens; on a real Mac every id is a CGDirectDisplayID.
    for d in displays {
        #expect(UInt32(d.id) != nil, "unexpected id \(d.id)")
        #expect(d.dolbyVision == nil)
    }
    if let primary = displays.first(where: \.isPrimary) {
        #expect(primary.id == String(CGMainDisplayID()))
    }
    // D5: the screen is reported as it is, no stop-gap downgrade of EDR.
    for (d, screen) in zip(displays, NSScreen.screens) {
        #expect(d.hdr == DisplayProbe.hdrStateFromEDRHeadroom(Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)))
    }
}
#endif
