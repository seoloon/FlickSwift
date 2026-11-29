import Testing
@testable import FlickUI

@Suite struct TouchTargetTests {
    @Test func paddingReachesFortyFour() {
        #expect(TouchTarget.padding(for: 36) == 4)
        #expect(TouchTarget.padding(for: 24) == 10)
        #expect(TouchTarget.padding(for: 44) == 0)
        #expect(TouchTarget.padding(for: 52) == 0)
    }
}
