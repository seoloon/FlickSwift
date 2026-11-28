import Testing
@testable import FlickUI

/// `lib/intro.ts`: one intro per `run`, held until released.
@MainActor
struct IntroControllerTests {
    @Test func playBumpsTheRun() {
        let intro = IntroController()
        #expect(intro.run == 0 && !intro.held)
        intro.play()
        #expect(intro.run == 1 && !intro.held)
        intro.play()
        #expect(intro.run == 2)
    }

    @Test func aHeldIntroWaitsForRelease() {
        let intro = IntroController()
        intro.play(held: true)
        #expect(intro.run == 1 && intro.held)
        intro.release()
        #expect(intro.run == 1 && !intro.held)
    }
}
