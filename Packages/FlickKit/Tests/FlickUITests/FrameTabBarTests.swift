import Testing
@testable import FlickUI

@Suite struct FrameTabBarTests {
    @Test func barHidesOnlyWhenScrolledWithFocusOutside() {
        #expect(FrameTabs.hidden(scrolled: true, focusInside: false))
        #expect(!FrameTabs.hidden(scrolled: true, focusInside: true))
        #expect(!FrameTabs.hidden(scrolled: false, focusInside: false))
    }

    @Test func bumpersStepThroughTheTabsAndWrap() {
        let items = NavItems.items(libraries: [], servers: [])   // home, libraries, search, settings
        #expect(FrameTabs.step(items: items, section: "settings", delta: 1)?.id == "home")
        #expect(FrameTabs.step(items: items, section: "home", delta: -1)?.id == "settings")
        #expect(FrameTabs.step(items: items, section: "", delta: 1)?.id == "libraries")   // max(index, 0) + delta
        #expect(FrameTabs.step(items: [], section: "home", delta: 1) == nil)
    }

    /// Pages start below the floating bar (`pt-6` + the 44 pt pill, `p-1.5`),
    /// both measured from the top safe area (tvOS overscan): `pageTop` 112 ≥ 80.
    @Test func pagesStartBelowTheBar() {
        #expect(Metrics.frame.pageTop >= 24 + 44 + 2 * 6)
    }
}
