import Testing
@testable import FlickUI

@Suite struct TapSeekTests {
    private let t0 = ContinuousClock.now

    @Test func thirdsMapToSides() {
        #expect(TapSeek.zone(x: 50, width: 900) == .back)
        #expect(TapSeek.zone(x: 450, width: 900) == nil)
        #expect(TapSeek.zone(x: 850, width: 900) == .forward)
    }

    @Test func tapsWithin600msAddUp() {
        var seek = TapSeek(side: .forward, totalMs: 0).adding(tapAt: t0, last: nil)
        seek = seek.adding(tapAt: t0 + .milliseconds(200), last: t0)
        seek = seek.adding(tapAt: t0 + .milliseconds(400), last: t0 + .milliseconds(200))
        #expect(seek.totalMs == 30_000)
        #expect(seek.side == .forward)
    }

    /// The window runs from the last tap: one 700 ms after it starts over at 10 s.
    @Test func aLateTapStartsOver() {
        var seek = TapSeek(side: .back, totalMs: 0).adding(tapAt: t0, last: nil)
        seek = seek.adding(tapAt: t0 + .milliseconds(200), last: t0)
        seek = seek.adding(tapAt: t0 + .milliseconds(900), last: t0 + .milliseconds(200))
        #expect(seek.totalMs == 10_000)
    }

    /// Three double taps forward 5 s before the end stop at the end; back from 4 s, at 0.
    @Test func seekStopsAtTheEnds() {
        #expect(TapSeek(side: .forward, totalMs: 30_000).target(fromMs: 3_595_000, durationMs: 3_600_000) == 3_600_000)
        #expect(TapSeek(side: .back, totalMs: 30_000).target(fromMs: 4_000, durationMs: 3_600_000) == 0)
        #expect(TapSeek(side: .forward, totalMs: 10_000).target(fromMs: 4_000, durationMs: nil) == 14_000)
    }
}
