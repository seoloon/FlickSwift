import Testing
import Foundation
@testable import FlickUI

// The timeline's pure parts (`PlayerView.tsx`, `Timeline`): the playhead's
// spring (`useSpring`, 380 / 42) stepped per frame, and where the chapter
// tooltip sits.

@MainActor @Suite struct TimelineTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    /// The first value, `animated: false`, and a frame after a gap of more
    /// than 0.3 s (the bar was hidden, the app was away) jump to the target.
    @Test func springFollowerSnapsAfterALongGap() {
        let spring = SpringFollower()
        #expect(spring.step(towards: 5_000, at: t0, animated: true) == 5_000, "nothing to move from")
        #expect(spring.step(towards: 15_000, at: t0.addingTimeInterval(0.5), animated: true) == 15_000, "a long gap is not animated")
        #expect(spring.step(towards: 25_000, at: t0.addingTimeInterval(0.51), animated: false) == 25_000, "Reduce Motion jumps")
        let moving = spring.step(towards: 35_000, at: t0.addingTimeInterval(0.52), animated: true)
        #expect(moving > 25_000 && moving < 35_000, "a frame later, a seek glides")
        #expect(spring.step(towards: 45_000, at: t0.addingTimeInterval(0.82 + 0.001), animated: true) == 45_000, "over 0.3 s: snap, not a clamped step")
    }

    /// While playing the bar draws 4 frames a second: a seek made between
    /// two of them still glides from the frame before.
    @Test func springFollowerGlidesAcrossAQuarterSecondFrame() {
        let spring = SpringFollower()
        _ = spring.step(towards: 100_000, at: t0, animated: true)
        let next = spring.step(towards: 110_000, at: t0.addingTimeInterval(0.27), animated: true)
        #expect(next > 100_000 && next < 110_000, "integrated over the gap, not snapped")
    }

    /// A ±10 s seek glides there and settles exactly on the target,
    /// without overshooting (380 / 42 is overdamped).
    @Test func springFollowerConvergesOnTheTarget() {
        let spring = SpringFollower()
        _ = spring.step(towards: 100_000, at: t0, animated: true)
        var last = 100_000.0
        var frame = 1
        while frame <= 60 {
            let value = spring.step(towards: 110_000, at: t0.addingTimeInterval(Double(frame) / 60), animated: true)
            #expect(value >= last && value <= 110_000, "frame \(frame): monotonic, no overshoot")
            last = value
            frame += 1
        }
        #expect(last == 110_000, "settled within a second")
        #expect(spring.step(towards: 110_000, at: t0.addingTimeInterval(61.0 / 60), animated: true) == 110_000)
    }

    /// The tooltip centres on the pointer, kept inside the bar by its own
    /// measured width (it can be up to 256 pt wide).
    @Test func chapterTooltipIsClampedByItsMeasuredWidth() {
        #expect(Timeline.tooltipCenter(at: 500, barWidth: 1_000, tooltipWidth: 120) == 500)
        #expect(Timeline.tooltipCenter(at: 10, barWidth: 1_000, tooltipWidth: 120) == 60)
        #expect(Timeline.tooltipCenter(at: 990, barWidth: 1_000, tooltipWidth: 256) == 872)
        #expect(Timeline.tooltipCenter(at: 50, barWidth: 200, tooltipWidth: 256) == 100, "wider than the bar: centred")
    }
}
