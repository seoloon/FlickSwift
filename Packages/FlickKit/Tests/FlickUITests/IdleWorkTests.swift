import Testing
import Foundation
@testable import FlickUI

// Less work while nothing changes on screen: the carousel's clock while held,
// the pointer's moves.

@MainActor @Suite struct IdleWorkTests {
    /// Time paused is never counted, even when the pause ends between two ticks
    /// (paused, the clock wakes only every 250 ms).
    @Test func theCarouselCountsNoTimeFromAPause() {
        let t0 = ContinuousClock.now
        let at = { (ms: Int) -> ContinuousClock.Instant in t0 + Duration.milliseconds(ms) }
        #expect(abs(SlideClock.played(since: at(0), resumed: at(-1000), now: at(33)) - 0.033) < 1e-9, "a tick in play")
        #expect(abs(SlideClock.played(since: at(0), resumed: at(200), now: at(250)) - 0.05) < 1e-9, "only since the pause ended")
        #expect(SlideClock.played(since: at(0), resumed: at(0), now: at(5000)) == 0.2, "a stalled main thread counts 0.2 s at most")
    }

    #if !os(tvOS)
    /// Content scrolling under a still pointer is not a move; a move is noted once.
    @Test func onlyARealPointerMoveCounts() {
        let spot = PointerSpot()
        let t0 = ContinuousClock.now
        #expect(spot.moved(to: CGPoint(x: 10, y: 10), now: t0))
        #expect(!spot.moved(to: CGPoint(x: 10, y: 10), now: t0 + .seconds(1)), "the same place")
        #expect(spot.movedAt == t0, "a still pointer keeps its time")
        #expect(spot.moved(to: CGPoint(x: 11, y: 10), now: t0 + .seconds(2)))
        #expect(spot.movedAt == t0 + .seconds(2))
    }
    #endif
}
