import Testing
@testable import FlickUI

/// The gamepad loop of `DESK/ui/src/nav/input.ts`, without a controller.
@Suite struct GamepadMapperTests {
    private func actions(_ out: [(InputAction, fallback: InputAction?)]) -> [InputAction] { out.map(\.0) }

    @Test func holdingAMoveRepeatsAfter380msThenEvery110ms() {
        var mapper = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        let down = GamepadSnapshot(dpad: SIMD2(0, -1))
        #expect(actions(mapper.step(down, now: .zero)) == [.move(.down)], "at once")
        #expect(actions(mapper.step(down, now: .milliseconds(379))).isEmpty)
        #expect(actions(mapper.step(down, now: .milliseconds(380))) == [.move(.down)], "REPEAT_DELAY")
        #expect(mapper.nextRepeat == .milliseconds(490))
        #expect(actions(mapper.step(down, now: .milliseconds(489))).isEmpty)
        #expect(actions(mapper.step(down, now: .milliseconds(490))) == [.move(.down)], "REPEAT_RATE")

        // Only moves repeat: a held button fires once per press.
        let a = GamepadSnapshot(a: true)
        #expect(actions(mapper.step(a, now: .seconds(1))) == [.activate])
        #expect(mapper.nextRepeat == nil, "the direction was let go")
        #expect(actions(mapper.step(a, now: .seconds(3))).isEmpty)
        #expect(actions(mapper.step(GamepadSnapshot(), now: .milliseconds(3100))).isEmpty)
        #expect(actions(mapper.step(a, now: .milliseconds(3200))) == [.activate], "a new press")
    }

    @Test func stickBelowTheDeadZoneIsStill() {
        var mapper = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        #expect(actions(mapper.step(GamepadSnapshot(leftStick: SIMD2(0.34, -0.34)), now: .zero)).isEmpty)
        #expect(actions(mapper.step(GamepadSnapshot(leftStick: SIMD2(-0.34, 0.34)), now: .seconds(1))).isEmpty)
        #expect(actions(mapper.step(GamepadSnapshot(leftStick: SIMD2(0.36, 0)), now: .seconds(2))) == [.move(.right)])
        #expect(actions(mapper.step(GamepadSnapshot(leftStick: SIMD2(0, 0.36)), now: .seconds(3))) == [.move(.up)], "y is positive up")
    }

    @Test func swapConfirmExchangesAAndB() {
        var plain = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        #expect(actions(plain.step(GamepadSnapshot(a: true), now: .zero)) == [.activate])
        #expect(actions(plain.step(GamepadSnapshot(b: true), now: .seconds(1))) == [.back])
        var swapped = GamepadMapper(deadzone: 0.35, swapConfirm: true)
        #expect(actions(swapped.step(GamepadSnapshot(a: true), now: .zero)) == [.back])
        #expect(actions(swapped.step(GamepadSnapshot(b: true), now: .seconds(1))) == [.activate])
    }

    @Test func startPlaysAndViewIsTheMenu() {
        var mapper = GamepadMapper(deadzone: 0.35, swapConfirm: false)
        #expect(actions(mapper.step(GamepadSnapshot(start: true), now: .zero)) == [.playPause])
        #expect(actions(mapper.step(GamepadSnapshot(view: true), now: .seconds(1))) == [.menu])
        let lb = mapper.step(GamepadSnapshot(lb: true), now: .seconds(2))
        #expect(lb.map(\.0) == [.seek(seconds: -10)] && lb.map(\.fallback) == [.tab(delta: -1)])
    }
}
