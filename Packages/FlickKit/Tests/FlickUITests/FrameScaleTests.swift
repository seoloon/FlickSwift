import Testing
import SwiftUI
@testable import FlickUI

@MainActor
struct FrameScaleTests {
    @Test func outsideFrameTheScaleIsOne() {
        #expect(FrameScale.factor(frame: false, width: 3000) == 1)
    }

    @Test func frameScaleFollowsTheDesktopRootFontSize() {
        #expect(abs(FrameScale.factor(frame: true, width: 1920) - 1.275) < 0.0001) // Apple TV: 20.4 / 16
        #expect(FrameScale.factor(frame: true, width: 1000) == 15.3 / 16) // clamp low
        #expect(FrameScale.factor(frame: true, width: 4000) == 34.0 / 16) // clamp high
    }

    @Test func frameMetricsScaleEveryLength() {
        let m = Metrics.frame(scale: 2)
        #expect(m.gutter == Metrics.frame.gutter * 2 && m.posterWidth == Metrics.frame.posterWidth * 2 && m.pageTop == Metrics.frame.pageTop * 2)
        #expect(m.cardGap == Metrics.frame.cardGap * 2 && m.heroMinHeight == Metrics.frame.heroMinHeight * 2)
        #expect(m.radiusLG == Metrics.frame.radiusLG * 2)
    }

    @Test func scaleOneIsTheBaseFrame() {
        #expect(Metrics.frame(scale: 1) == Metrics.frame)
    }

    @Test func updateFollowsTheWidthOnlyInsideFrame() {
        let scale = FrameScale.shared
        let before = scale.factor
        defer { scale.update(frame: before != 1, width: 1920) }
        scale.update(frame: true, width: 4000)
        #expect(scale.factor == 34.0 / 16)
        scale.update(frame: false, width: 4000)
        #expect(scale.factor == 1)
    }
}
