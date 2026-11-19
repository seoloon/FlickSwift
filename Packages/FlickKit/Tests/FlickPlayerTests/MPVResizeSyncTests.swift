import Testing
@testable import FlickPlayer

// R-T16-2: mpv's VO follows its layer through a forced reconfigure
// (`MPVResizeSync`): the aspect is nudged by one pixel of width, then given
// back, each step once the VO shows the change.

@Suite struct MPVResizeSyncTests {
    private let full = MPVResizeSync.Shape(w: 1920, h: 1080, dw: 1920, dh: 1080, par: 1)
    private let nudged = MPVResizeSync.Shape(w: 1920, h: 1080, dw: 1921, dh: 1080, par: 1921.0 / 1920)

    @Test func aResizeNudgesTheAspectThenGivesItBack() {
        var sync = MPVResizeSync()
        #expect(sync.reconfigured(full).isEmpty, "a reconfigure alone changes nothing")
        let first = sync.resized()
        #expect(first == [String(format: "%.9f", 1921.0 / 1080)], "one pixel wider: \(first)")
        #expect(sync.phase == .nudging(from: full))
        #expect(sync.reconfigured(full).isEmpty, "the same frames again: still waiting")
        #expect(sync.reconfigured(nudged) == ["no"], "the VO reconfigured: the option goes back")
        #expect(sync.reconfigured(nudged).isEmpty)
        #expect(sync.reconfigured(full).isEmpty)
        #expect(sync.phase == .idle)
    }

    @Test func resizesDuringACycleRunOneMoreAfterIt() {
        var sync = MPVResizeSync()
        _ = sync.reconfigured(full)
        #expect(sync.resized().count == 1)
        #expect(sync.resized().isEmpty, "a cycle is under way")
        #expect(sync.resized().isEmpty)
        #expect(sync.reconfigured(nudged) == ["no"])
        #expect(sync.reconfigured(full).count == 1, "one more cycle for the sizes that came meanwhile")
        #expect(sync.pending == false)
    }

    @Test func noVideoNoCycleUntilItComes() {
        var sync = MPVResizeSync()
        #expect(sync.resized().isEmpty, "no VO configured yet")
        #expect(sync.reconfigured(nil).isEmpty)
        #expect(sync.reconfigured(full).count == 1, "the resize is served once there is video")
    }

    @Test func aNewFileGivesTheOptionBackAndForgetsTheOldFrames() {
        var sync = MPVResizeSync(restore: "2.35")
        _ = sync.reconfigured(full)
        _ = sync.resized()
        #expect(sync.reset() == ["2.35"], "the user's own value comes back")
        #expect(sync.phase == .idle)
        #expect(sync.reset().isEmpty)
        #expect(sync.resized().isEmpty, "the old file's frames are not nudged")
    }

    @Test func aPauseDuringACycleAsksForARedraw() {
        var sync = MPVResizeSync()
        #expect(!sync.needsRefresh(paused: true), "nothing under way")
        _ = sync.reconfigured(full)
        _ = sync.resized()
        #expect(sync.needsRefresh(paused: true))
        #expect(!sync.needsRefresh(paused: false))
        _ = sync.reconfigured(nudged)
        #expect(sync.needsRefresh(paused: true), "the give-back must reach the VO too")
    }

    @Test func theNudgeStaysInTheOptionsRange() {
        #expect(MPVResizeSync.Shape(w: 720, h: 480, dw: 720, dh: 540, par: 0.889).nudgedAspect.map { abs($0 - 0.889 * 1.5 * 721 / 720) < 1e-9 } == true)
        #expect(MPVResizeSync.Shape(w: 10_000, h: 100, dw: 10_000, dh: 100, par: 1).nudgedAspect == nil, "over 10")
        #expect(MPVResizeSync.Shape(videoOutParams: .map(["w": .int64(1920), "h": .int64(1080), "dw": .int64(1920), "dh": .int64(1080), "par": .double(1)])) == full)
        #expect(MPVResizeSync.Shape(videoOutParams: MPVNode.none) == nil)
    }
}
