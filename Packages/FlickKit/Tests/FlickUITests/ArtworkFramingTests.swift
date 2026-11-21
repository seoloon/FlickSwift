import Testing
import SwiftUI
@testable import FlickUI

@Suite struct ArtworkFramingTests {
    private let thumb = CGSize(width: 320, height: 180)
    private let poster = CGSize(width: 120, height: 180)

    private func covers(_ rect: CGRect, _ box: CGSize) -> Bool {
        rect.minX <= 0.001 && rect.minY <= 0.001 && rect.maxX >= box.width - 0.001 && rect.maxY >= box.height - 0.001
    }

    @Test func portraitSourceFillsAThumbCentred() {
        let r = Positioned.placement(CGSize(width: 1000, height: 1500), in: thumb, .fill, .center)
        #expect(covers(r, thumb))
        #expect(abs(r.midX - 160) < 0.001 && abs(r.midY - 90) < 0.001)
    }

    @Test func landscapeSourceFillsAPosterCentred() {
        let r = Positioned.placement(CGSize(width: 1920, height: 1080), in: poster, .fill, .center)
        #expect(covers(r, poster))
        #expect(abs(r.midX - 60) < 0.001 && abs(r.midY - 90) < 0.001)
    }

    @Test func smallSourceIsScaledUpToFill() {
        let r = Positioned.placement(CGSize(width: 40, height: 60), in: poster, .fill, .center)
        #expect(covers(r, poster))
    }

    @Test func anchorKeepsTheChosenPoint() {
        let r = Positioned.placement(CGSize(width: 1000, height: 1500), in: thumb, .fill, UnitPoint(x: 0.5, y: 0))
        #expect(r.minY == 0 && covers(r, thumb))
    }
}
