import Foundation
import Testing
@testable import FlickServer

// Port of DESK `crates/flicksync/src/sync.rs` tests (22), same numbers.
// The manual clock is a plain `now` in local monotonic milliseconds.
@Suite struct SyncEngineTests {
    private let serverEpoch: Double = 1_790_000_000_000

    /// Engine whose clock offset maps local 0 ms to `serverEpoch`.
    private func engine() -> SyncEngine {
        var e = SyncEngine(config: SyncConfig())
        e.clock.record(sentAt: 0, receivedAt: 0, serverTime: serverEpoch)
        return e
    }

    private func snap(_ state: PlayState, _ position: Double, _ rate: Double, _ serverTime: Double, _ sequence: UInt64) -> PlaybackSnapshot {
        PlaybackSnapshot(state: state, position: position, rate: rate, serverTime: serverTime, sequence: sequence)
    }

    private func local(_ position: Double, _ paused: Bool, _ rate: Double) -> LocalPlayback {
        LocalPlayback(ready: true, position: position, paused: paused, buffering: false, rate: rate)
    }

    /// Engine already past its first (immediate) evaluation, at local time 0.
    private func settled(_ rate: Double) -> SyncEngine {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 100, rate, serverEpoch, 1), heartbeat: false)
        _ = e.evaluate(local(100, false, rate), now: 0)
        return e
    }

    private func isSeek(_ a: PlayerAction?, to p: Double? = nil) -> Bool {
        guard case let .seek(at)? = a else { return false }
        return p.map { abs(at - $0) < 1e-6 } ?? true
    }

    @Test func expectedPositionAdvancesWithTimeAndRate() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 100, 1, serverEpoch, 1), heartbeat: false)
        #expect(abs(e.canonicalPosition(now: 500)! - 100.5) < 1e-9)
        _ = e.applySnapshot(snap(.playing, 100, 2, serverEpoch, 2), heartbeat: false)
        #expect(abs(e.canonicalPosition(now: 500)! - 101.0) < 1e-9)
    }

    @Test func pausedPositionDoesNotAdvance() {
        var e = engine()
        _ = e.applySnapshot(snap(.paused, 42, 1, serverEpoch, 1), heartbeat: false)
        #expect(e.canonicalPosition(now: 60_000) == 42.0)
    }

    @Test func staleSnapshotsAreIgnored() {
        var e = engine()
        #expect(e.applySnapshot(snap(.playing, 10, 1, serverEpoch, 43), heartbeat: false) == .accepted)
        #expect(e.applySnapshot(snap(.paused, 99, 1, serverEpoch, 42), heartbeat: false) == .stale)
        #expect(e.lastSequence == 43)
        #expect(e.snapshot?.state == .playing)
        // The same sequence (heartbeat) is accepted.
        #expect(e.applySnapshot(snap(.playing, 10, 1, serverEpoch, 43), heartbeat: true) == .accepted)
    }

    @Test func staleCorrectionsAreIgnored() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 10, 1, serverEpoch, 9), heartbeat: false)
        #expect(e.applyCorrection(.seek(position: 1, sequence: 8), now: 0) == .stale)
        #expect(e.applyCorrection(.adjustRate(rate: 1.03, durationMs: 1000, sequence: 9), now: 0) == .accepted)
    }

    /// Drift table: (drift in ms, expected outcome) for a client ahead (+) and behind (-).
    @Test func driftCorrectionThresholds() throws {
        enum Want { case nothing, rate(Double), seek }
        let cases: [(Double, Want)] = [
            (0, .nothing), (50, .nothing),
            (100.5, .rate(0.02)), (300, .rate(0.02)),
            (500.5, .rate(0.05)), (1000, .rate(0.05)),
            (2000, .seek),
        ]
        for sign in [1.0, -1.0] {
            for (drift, want) in cases {
                var e = settled(1)
                let now = 10_000.0
                // Canonical position now: 110.0 s.
                let ev = e.evaluate(local(110 + sign * drift / 1000, false, 1), now: now)
                switch want {
                case .nothing:
                    #expect(ev.actions.isEmpty, "\(sign * drift): \(ev.actions)")
                case let .rate(amount):
                    let target = 1 - sign * amount
                    try #require(ev.actions.count == 1, "\(sign * drift): \(ev.actions)")
                    guard case let .setRate(r) = ev.actions[0] else {
                        Issue.record("\(ev.actions)")
                        continue
                    }
                    #expect(abs(r - target) < 1e-9, "\(sign * drift): \(r) vs \(target)")
                case .seek:
                    #expect(isSeek(ev.actions.first, to: 110), "\(ev.actions)")
                }
                #expect(abs(ev.driftMs - sign * drift) < 1e-6)
            }
        }
    }

    @Test func correctionIsAMultiplierAroundTheUserRate() {
        var e = settled(1.5)
        var now = 10_000.0
        // Canonical: 100 + 10 * 1.5 = 115. Local is 300 ms ahead.
        let ev = e.evaluate(local(115.3, false, 1.5), now: now)
        guard case let .setRate(r)? = ev.actions.first else {
            Issue.record("\(ev.actions)")
            return
        }
        #expect(abs(r - 1.5 * 0.98) < 1e-9)
        // Back in sync: restored to exactly the user's rate.
        now += 400
        #expect(e.evaluate(local(115.6, false, 1.5 * 0.98), now: now).actions == [.setRate(1.5)])
    }

    @Test func hysteresisAvoidsFlappingAroundTheThreshold() {
        var e = settled(1)
        let now = 10_000.0
        _ = e.evaluate(local(110.2, false, 1), now: now) // 200 ms ahead: start slowing
        // 80 ms is under ignore (100) but above the stop threshold (50): keep correcting.
        let ev = e.evaluate(local(110.08, false, 0.98), now: now)
        #expect(ev.actions.isEmpty, "\(ev.actions)")
        #expect(abs(ev.multiplier - 0.98) < 1e-9)
        #expect(e.evaluate(local(110.03, false, 0.98), now: now).actions == [.setRate(1)])
    }

    @Test func hardSeeksRespectTheCooldown() {
        var e = settled(1)
        var now = 10_000.0
        #expect(isSeek(e.evaluate(local(120, false, 1), now: now).actions.first))
        now += 400
        // Still far off right after: no second seek, strong rate correction instead.
        let ev = e.evaluate(local(120, false, 1), now: now)
        #expect(!ev.actions.contains { isSeek($0) }, "\(ev.actions)")
        if case let .setRate(r)? = ev.actions.first { #expect(r < 1) } else { Issue.record("\(ev.actions)") }
        now += 3000
        #expect(isSeek(e.evaluate(local(130, false, 1), now: now).actions.first))
    }

    @Test func aNewCanonicalStateSeeksImmediatelyEvenForModerateDrift() {
        var e = settled(1)
        let now = 1000.0
        _ = e.applySnapshot(snap(.playing, 300, 1, serverEpoch + 1000, 2), heartbeat: false)
        #expect(isSeek(e.evaluate(local(101, false, 1), now: now).actions.first, to: 300))
        // 300 ms off after a seek command: immediate seek, not a slow rate correction.
        _ = e.applySnapshot(snap(.playing, 300, 1, serverEpoch + 1000, 3), heartbeat: false)
        #expect(isSeek(e.evaluate(local(300.3, false, 1), now: now).actions.first))
    }

    @Test func pauseFromTheRoomPausesAndLandsOnTheCanonicalPosition() {
        var e = settled(1)
        _ = e.applySnapshot(snap(.paused, 123.4, 1, serverEpoch + 500, 2), heartbeat: false)
        #expect(e.evaluate(local(123.9, false, 1), now: 0).actions == [.pause, .seek(123.4)])
    }

    @Test func joinWhilePausedLoadsPausedAtThePosition() {
        var e = engine()
        _ = e.applySnapshot(snap(.paused, 50, 1, serverEpoch, 5), heartbeat: false)
        #expect(e.evaluate(local(0, true, 1), now: 0).actions == [.seek(50)])
    }

    @Test func joinWhilePlayingStartsAtTheDerivedPosition() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 100, 1, serverEpoch - 5_000, 5), heartbeat: false)
        let now = 2_000.0
        // Position had advanced 5 s before we received it, plus 2 s since.
        let ev = e.evaluate(local(0, true, 1), now: now)
        #expect(ev.actions.first == .play)
        #expect(isSeek(ev.actions.dropFirst().first, to: 107))
    }

    @Test func nothingHappensUntilTheMediaIsReady() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 100, 1, serverEpoch, 5), heartbeat: false)
        var l = local(0, true, 1)
        l.ready = false
        #expect(e.evaluate(l, now: 0).actions.isEmpty)
    }

    @Test func bufferingNeitherCorrectsNorPausesTheRoomAndResyncsAfter() {
        var e = settled(1)
        var l = local(105, false, 1)
        l.buffering = true
        let now = 10_000.0
        #expect(e.evaluate(l, now: now).actions.isEmpty)
        // The room kept playing: no report, no pause command.
        #expect(e.report(l) == nil)
        // Back: 5 s behind the room, resync immediately.
        l.buffering = false
        let ev = e.evaluate(l, now: now)
        #expect(isSeek(ev.actions.first, to: 110), "\(ev.actions)")
    }

    @Test func serverRateCorrectionTakesOverUntilItExpires() {
        var e = settled(1)
        var now = 1000.0
        _ = e.applyCorrection(.adjustRate(rate: 1.03, durationMs: 2000, sequence: 1), now: now)
        #expect(e.evaluate(local(101, false, 1), now: now).actions == [.setRate(1.03)])
        now += 2500
        #expect(e.evaluate(local(103.5, false, 1.03), now: now).actions == [.setRate(1)])
    }

    // MARK: Feedback prevention

    @Test func remotePauseDoesNotGenerateAPauseCommand() {
        var e = settled(1)
        _ = e.applySnapshot(snap(.paused, 10, 1, serverEpoch, 2), heartbeat: false)
        #expect(e.evaluate(local(10, false, 1), now: 0).actions.contains(.pause))
        // The player then reports its own pause: it was applied by remoteSync.
        #expect(e.outbound(origin: .remoteSync, intent: .pause(position: 10)) == nil)
    }

    @Test func internalCorrectionDoesNotGenerateAUserEvent() {
        let e = settled(1)
        #expect(e.outbound(origin: .internalCorrection, intent: .rate(rate: 0.98)) == nil)
        #expect(e.outbound(origin: .internalCorrection, intent: .seek(position: 5)) == nil)
    }

    @Test func userActionsBecomeCommandsWithTheLastAppliedSequence() {
        let e = settled(1)
        #expect(e.outbound(origin: .user, intent: .seek(position: 540.25)) == .seek(position: 540.25, sequence: 1))
        #expect(e.outbound(origin: .user, intent: .play) == .play(position: nil, sequence: 1))
    }

    // MARK: Clock

    @Test func clockSyncUsesTheLowestRTTSampleAndSmoothsRTT() throws {
        var c = ClockSync()
        // Slow, asymmetric sample.
        c.record(sentAt: 0, receivedAt: 400, serverTime: 1_000_200 + 150)
        // Fast sample: rtt 20, true offset 1_000_000.
        c.record(sentAt: 1000, receivedAt: 1020, serverTime: 1_000_000 + 1010)
        #expect(abs(c.offsetMs - 1_000_000) < 1e-6)
        let rtt = try #require(c.rttMs)
        #expect(rtt > 20 && rtt < 400, "one bad sample must not dominate: \(rtt)")
        #expect(abs(c.serverNow(5) - 1_000_005) < 1e-6)
    }

    @Test func clockSyncIgnoresNonsenseSamples() {
        var c = ClockSync()
        c.record(sentAt: 10, receivedAt: 5, serverTime: 1)
        #expect(!c.hasEstimate)
    }

    @Test func reportsAreSilentWhenNotReadyAndCarrySequenceAndRTT() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 1, 1, serverEpoch, 7), heartbeat: false)
        var l = local(1, false, 1)
        guard case let .syncReport(_, sequence, _, buffering, _)? = e.report(l) else {
            Issue.record("no report")
            return
        }
        #expect(sequence == 7 && buffering == false)
        l.ready = false
        #expect(e.report(l) == nil)
    }

    @Test func resetForgetsTheRoomButKeepsTheClockEstimate() {
        var e = engine()
        _ = e.applySnapshot(snap(.playing, 1, 1, serverEpoch, 7), heartbeat: false)
        e.reset()
        #expect(e.snapshot == nil)
        #expect(e.lastSequence == 0)
        #expect(e.clock.hasEstimate)
    }
}
