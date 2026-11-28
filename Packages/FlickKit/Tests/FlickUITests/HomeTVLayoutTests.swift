import Testing
import SwiftUI
@testable import FlickUI

struct HomeTVLayoutTests {
    @Test func heroFillsTheScreenButThePeek() {
        #expect(HomeTVLayout.heroHeight(screen: 1080, peek: 96) == 984)
    }

    @Test func resumeCardsAreAQuarterLarger() {
        #expect(HomeTVLayout.resumeThumbWidth(.frame(scale: 1)) == CGFloat(Metrics.frame(scale: 1).thumbWidth * 1.25))
    }
}
