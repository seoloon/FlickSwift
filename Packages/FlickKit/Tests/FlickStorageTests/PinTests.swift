import Foundation
import Testing
import FlickCore
@testable import FlickStorage

// Port of DESK `crates/storage/src/pin.rs` tests.
@Suite struct PinTests {
    typealias Instant = ContinuousClock.Instant

    private func configWithPin() throws -> ProfilesConfig {
        let kid = Profile(name: "Kid", color: "#ff6b6b")
        var parent = Profile(name: "Parent", color: "#5e8bff")
        parent.pin = try PIN.hash("9876")
        var config = ProfilesConfig()
        config.enabled = true
        config.profiles = [kid, parent]
        return config
    }

    @Test func pinsHashAndVerify() throws {
        let h = try PIN.hash("0427")
        #expect(!h.contains("0427"))
        #expect(PIN.verify(hash: h, pin: "0427"))
        #expect(!PIN.verify(hash: h, pin: "0428"))
        #expect(!PIN.verify(hash: "garbage", pin: "0427"))
    }

    @Test func hashIsAnArgon2idPHCStringWithTheDesktopsParameters() throws {
        let h = try PIN.hash("0427")
        #expect(h.hasPrefix("$argon2id$v=19$m=19456,t=2,p=1$"), "\(h)")
        #expect(try PIN.hash("0427") != h, "a fresh salt each time")
    }

    @Test func verifyReadsTheParametersFromTheString() throws {
        // Hashed with other parameters than ours: still verifies.
        let cheap = try #require(PIN.hashForTesting("1234", ops: 1, mem: 8 * 1024 * 1024))
        #expect(cheap.contains("m=8192,t=1,p=1"), "\(cheap)")
        #expect(PIN.verify(hash: cheap, pin: "1234"))
        #expect(!PIN.verify(hash: cheap, pin: "1235"))
    }

    @Test func onlyFourDigitsArePins() {
        for bad in ["", "123", "12345", "12a4", "１２３４"] {
            do {
                _ = try PIN.hash(bad)
                Issue.record("accepted \(bad.debugDescription)")
            } catch {
                #expect(error == .invalid(FlickCode.profPinFormat.tag("A PIN is exactly 4 digits.")), "\(bad.debugDescription)")
                #expect(error.code == "FLK-PROF-003")
            }
        }
    }

    @Test func guardLocksAfterFiveFailuresThenLonger() {
        let t0 = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<4 { g.fail(now: t0) }
        #expect(g.check(now: t0) == nil)
        g.fail(now: t0)
        #expect(g.check(now: t0) == .seconds(30))
        #expect(g.check(now: t0 + .seconds(31)) == nil)
        g.fail(now: t0 + .seconds(31))
        #expect(g.check(now: t0 + .seconds(31)) == .seconds(60))
        g.fail(now: t0)
        #expect(g.check(now: t0) == .seconds(300))
        g.succeed()
        #expect(g.check(now: t0) == nil)
    }

    @Test func checkPinReportsWrongThenLocked() throws {
        let h = try PIN.hash("1111")
        let now = ContinuousClock.now
        var g = PinGuard()
        try PIN.checkPIN(hash: nil, given: nil, guard: &g, now: now)
        #expect(throws: FlickError.wrongPin) { try PIN.checkPIN(hash: h, given: nil, guard: &g, now: now) }
        for _ in 0..<4 { _ = try? PIN.checkPIN(hash: h, given: "0000", guard: &g, now: now) }
        #expect(throws: FlickError.pinLocked(30)) { try PIN.checkPIN(hash: h, given: "0000", guard: &g, now: now) }
        do {
            try PIN.checkPIN(hash: h, given: "1111", guard: &g, now: now)
            Issue.record("even the right PIN waits")
        } catch {
            guard case .pinLocked = error else { Issue.record("\(error)"); return }
        }
        try PIN.checkPIN(hash: h, given: "1111", guard: &g, now: now + .seconds(30))
    }

    @Test func checkPinMissingPinIsAPromptNotAnAttempt() throws {
        let h = try PIN.hash("1111")
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<6 {
            #expect(throws: FlickError.wrongPin) { try PIN.checkPIN(hash: h, given: nil, guard: &g, now: now) }
        }
        #expect(g.check(now: now) == nil, "asking for the PIN never locks anyone out")
        for _ in 0..<5 { _ = try? PIN.checkPIN(hash: h, given: "0000", guard: &g, now: now) }
        do {
            try PIN.checkPIN(hash: h, given: nil, guard: &g, now: now)
            Issue.record("still locked while locked")
        } catch {
            guard case .pinLocked = error else { Issue.record("\(error)"); return }
        }
    }

    @Test func lockedWaitIsAtLeastOneSecond() throws {
        let h = try PIN.hash("1111")
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<5 { g.fail(now: now) }
        #expect(throws: FlickError.pinLocked(1)) {
            try PIN.checkPIN(hash: h, given: "1111", guard: &g, now: now + .milliseconds(29_500))
        }
    }

    @Test func turningMultiUserOffOrChangingModeNeedsAPin() throws {
        let c = try configWithPin()
        #expect(throws: FlickError.wrongPin) { try PIN.authorizeConfigChange(c, enabled: false, mode: c.mode, pin: nil) }
        #expect(throws: FlickError.wrongPin) { try PIN.authorizeConfigChange(c, enabled: true, mode: .local, pin: "0000") }
        try PIN.authorizeConfigChange(c, enabled: false, mode: c.mode, pin: "9876")
        try PIN.authorizeConfigChange(c, enabled: true, mode: c.mode, pin: nil) // ask-on-startup alone is not guarded
    }

    @Test func noPinAnywhereMeansNoLock() throws {
        var c = try configWithPin()
        c.profiles[1].pin = nil
        try PIN.authorizeConfigChange(c, enabled: false, mode: .linked, pin: nil)
        try PIN.authorizeConfigChange(ProfilesConfig(), enabled: true, mode: .local, pin: nil) // turning it on is free
    }

    @Test func guardedANonSensitiveChangeWithJunkPinDoesNotTouchTheGuard() throws {
        let c = try configWithPin()
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<4 { g.fail(now: now) }
        try PIN.authorizeConfigChangeGuarded(c, enabled: true, mode: c.mode, pin: "0000", guard: &g, now: now)
        g.fail(now: now)
        #expect(g.check(now: now) == .seconds(30), "the 4 prior failures were preserved")
    }

    @Test func guardedWrongPinOnASensitiveChangeCountsTowardTheLock() throws {
        let c = try configWithPin()
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<4 {
            #expect(throws: FlickError.wrongPin) {
                try PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "0000", guard: &g, now: now)
            }
        }
        #expect(throws: FlickError.pinLocked(30)) {
            try PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "0000", guard: &g, now: now)
        }
    }

    @Test func guardedMissingPinIsNotAnAttempt() throws {
        let c = try configWithPin()
        let now = ContinuousClock.now
        var g = PinGuard()
        #expect(throws: FlickError.wrongPin) {
            try PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: nil, guard: &g, now: now)
        }
        #expect(g.check(now: now) == nil, "no PIN typed is a prompt, not a failure")
    }

    @Test func guardedRightPinResetsTheGuard() throws {
        let c = try configWithPin()
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<3 { _ = try? PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "0000", guard: &g, now: now) }
        try PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "9876", guard: &g, now: now)
        #expect(g.check(now: now) == nil)
        for _ in 0..<3 { _ = try? PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "0000", guard: &g, now: now) }
        #expect(g.check(now: now) == nil, "three more wrong guesses do not lock yet")
    }

    @Test func guardedALockedGuardDoesNotBlockANonSensitiveChange() throws {
        let c = try configWithPin()
        let now = ContinuousClock.now
        var g = PinGuard()
        for _ in 0..<5 { _ = try? PIN.authorizeConfigChangeGuarded(c, enabled: false, mode: c.mode, pin: "0000", guard: &g, now: now) }
        #expect(g.check(now: now) == .seconds(30), "guard is locked")
        try PIN.authorizeConfigChangeGuarded(c, enabled: true, mode: c.mode, pin: nil, guard: &g, now: now)
    }
}
