import Testing
@testable import FlickUI

/// The launch animation's timeline (`T` and `useFlick` of `FlickIntro.tsx`).
struct IntroTimelineTests {
    @Test func stemRisesBetween100And800ms() {
        #expect(IntroTimeline.values(frame: 0, height: 1080).stemRest == 1)
        #expect(IntroTimeline.values(frame: 48, height: 1080).stemRest == 0) // 0.8 s
    }

    @Test func barsStartHiddenBehindTheStem() {
        let v = IntroTimeline.values(frame: 0, height: 1080)
        #expect(v.topX == -290 && v.midX == -250)
    }

    @Test func lettersArriveOneAfterTheOther() {
        let v = IntroTimeline.values(frame: 90, height: 1080) // 1.5 s
        #expect(v.letters.count == 4 && v.letters[0] > v.letters[3])
    }

    @Test func outFadesFrom2150To2550ms() {
        #expect(IntroTimeline.values(frame: 129, height: 1080).out == 0)
        #expect(IntroTimeline.values(frame: 153, height: 1080).out == 1)
    }

    @Test func everyValueIsFiniteOnEveryFrame() {
        for frame in 0...IntroTimeline.frames {
            let v = IntroTimeline.values(frame: frame, height: 1080)
            let all = [v.stemRest, v.stemV, v.topX, v.topV, v.midX, v.midV, v.slide, v.out, v.wordScale, v.glow, v.sweep] + v.letters
            #expect(all.allSatisfy { $0.isFinite }, "frame \(frame)")
        }
    }

    /// Reference values from the desktop's Remotion 4.0.529 (`spring`,
    /// `Easing.bezier`) run under Node at frame 40 and 90.
    @Test func springAndEasingMatchRemotion() {
        let v40 = IntroTimeline.values(frame: 40, height: 1080)
        #expect(abs(v40.topX - 18.998691627602064) < 1e-9) // overshooting its rest
        #expect(abs(v40.midX - -50.41559208320129) < 1e-9)
        #expect(abs(IntroTimeline.values(frame: 90, height: 1080).letters[0] - 0.9971117668193125) < 1e-9)
    }

    @Test func barsOvershootAHairThenSettle() {
        let tops = (0...IntroTimeline.frames).map { IntroTimeline.values(frame: $0, height: 1080).topX }
        #expect(tops.max()! > 19 && tops.max()! < 20) // 19.74 at the desktop
        #expect(abs(tops.last!) < 0.001)
    }

    @Test func slideIsSymmetricHalfwayThrough() {
        // EASE (0.76, 0, 0.24, 1) is point-symmetric: half the time, half the way.
        #expect(abs(IntroTimeline.values(frame: 78, height: 1080).slide - 0.5) < 1e-6) // 1.3 s, mid 1.0–1.6
    }
}
