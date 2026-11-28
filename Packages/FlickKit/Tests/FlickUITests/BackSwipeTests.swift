import Testing
import CoreGraphics
@testable import FlickUI

@Suite("BackSwipe")
struct BackSwipeTests {
    @Test func startsOnlyNearTheLeftEdge() {
        #expect(BackSwipe.starts(at: 12, canGoBack: true))
        #expect(!BackSwipe.starts(at: 40, canGoBack: true))
    }

    @Test func neverStartsOnTheRoot() {
        #expect(!BackSwipe.starts(at: 12, canGoBack: false))
    }

    @Test func commitsPastAThird() {
        #expect(BackSwipe.commits(translation: 0.36 * 390, velocity: 0, width: 390))
    }

    @Test func commitsOnAFlick() {
        #expect(BackSwipe.commits(translation: 40, velocity: 900, width: 390))
    }

    @Test func aShortSlowSwipeStays() {
        #expect(BackSwipe.commits(translation: 60, velocity: 100, width: 390) == false)
    }

    @Test func onlyARightwardDragCounts() {
        #expect(BackSwipe.isHorizontal(CGSize(width: 60, height: 10)))
        #expect(!BackSwipe.isHorizontal(CGSize(width: 30, height: 80)))
        #expect(!BackSwipe.isHorizontal(CGSize(width: -60, height: 0)))
    }

    @Test func progressIsClamped() {
        #expect(BackSwipe.progress(translation: -50, width: 390) == 0)
        #expect(BackSwipe.progress(translation: 500, width: 390) == 1)
    }
}
