import Testing
@testable import FlickUI

// A swipe on the Siri Remote's surface (`Scrub`): the whole width is five
// minutes, never past the start or the end. The model's side (Back drops
// it, select seeks) is in `PlayerModelTests.backCancelsWithoutSeeking`,
// which needs that suite's player fixture.

@Suite struct ScrubTests {
    @Test func aFullSwipeIsFiveMinutes() {
        let s = Scrub(originMs: 600_000, targetMs: 600_000).moved(byFraction: 1, durationMs: 3_600_000)
        #expect(s.targetMs == 900_000)
    }

    @Test func scrubStopsAtTheEnds() {
        #expect(Scrub(originMs: 60_000, targetMs: 60_000).moved(byFraction: -1, durationMs: 3_600_000).targetMs == 0)
        #expect(Scrub(originMs: 3_590_000, targetMs: 3_590_000).moved(byFraction: 1, durationMs: 3_600_000).targetMs == 3_600_000)
    }

    @Test func noDurationNoScrub() {
        let s = Scrub(originMs: 0, targetMs: 0)
        #expect(s.moved(byFraction: 1, durationMs: nil) == s)
    }
}
