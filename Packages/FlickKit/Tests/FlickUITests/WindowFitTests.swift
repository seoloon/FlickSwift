#if os(macOS)
import Testing
import CoreGraphics
@testable import FlickUI

/// A window wider than its screen (TestFlight 1.0 (3): 2744 pt on 1440)
/// comes back inside the visible area; one that fits keeps its frame.
@Suite struct WindowFitTests {
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)

    @Test func anUltrawideFrameComesBackOnScreen() {
        #expect(WindowFit.fitted(CGRect(x: -1, y: 0, width: 2744, height: 870), in: visible) == visible)
    }

    @Test func aFrameThatFitsStaysWhereItIs() {
        let frame = CGRect(x: 100, y: 50, width: 900, height: 600)
        #expect(WindowFit.fitted(frame, in: visible) == frame)
    }

    @Test func aFrameHangingOffAnEdgeIsMovedNotShrunk() {
        #expect(WindowFit.fitted(CGRect(x: 1000, y: 0, width: 900, height: 600), in: visible) == CGRect(x: 540, y: 0, width: 900, height: 600))
    }
}
#endif
