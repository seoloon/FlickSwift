import Testing
import Foundation
@testable import FlickUI

// The volume bar's draft (`VolumeControl` in `PlayerView.tsx`): the value
// being set shows at once and stands 700 ms after the last change, the
// engine only gets values it does not have yet, and keys step by 5.

@Suite struct VolumeControlTests {
    private let t0 = ContinuousClock.now

    @Test func theDraftStandsFor700msAfterTheLastChange() {
        var draft = VolumeDraft()
        #expect(draft.shown(engine: 80, muted: false) == 80, "no draft: the engine's value")
        #expect(draft.shown(engine: 80, muted: true) == 0, "muted shows empty")
        _ = draft.change(to: 40, at: t0)
        #expect(draft.shown(engine: 80, muted: false) == 40)
        draft.settle(at: t0 + .milliseconds(699))
        #expect(draft.shown(engine: 80, muted: false) == 40, "held")
        _ = draft.change(to: 45, at: t0 + .milliseconds(500))
        draft.settle(at: t0 + .milliseconds(1_000))
        #expect(draft.shown(engine: 80, muted: false) == 45, "each change restarts the hold")
        draft.settle(at: t0 + .milliseconds(1_200))
        #expect(draft.shown(engine: 45, muted: false) == 45)
        #expect(draft.value == nil, "given up 700 ms after the last change: the engine shows again")
    }

    @Test func theEngineOnlyGetsNewValuesClampedTo0Through100() {
        var draft = VolumeDraft()
        #expect(draft.change(to: 40, at: t0) == 40)
        #expect(draft.change(to: 40, at: t0 + .milliseconds(10)) == nil, "the same value is not sent twice")
        #expect(draft.change(to: 130, at: t0 + .milliseconds(20)) == 100)
        #expect(draft.change(to: -3, at: t0 + .milliseconds(30)) == 0)
        draft.settle(at: t0 + .seconds(1))
        #expect(draft.change(to: 0, at: t0 + .seconds(2)) == 0, "after the hold, sent again")
    }

    @Test func keysStepByFive() {
        #expect(VolumeDraft.stepped(50, up: true) == 55)
        #expect(VolumeDraft.stepped(50, up: false) == 45)
        #expect(VolumeDraft.stepped(98, up: true) == 100)
        #expect(VolumeDraft.stepped(3, up: false) == 0)
    }
}
