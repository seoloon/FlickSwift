import Testing
import FlickCore
import FlickPlayer
@testable import FlickUI

// `PlaybackClock`: the interpolated position of
// `DESK/ui/src/features/player/store.ts` (`MAX_AHEAD_MS`, `STALE_MS`, `seekTo`).
@Suite struct PlaybackClockTests {
    private func state(_ phase: Phase, at position: Int, duration: Int? = 600_000) -> PlayerSnapshot {
        var s = PlayerSnapshot()
        s.phase = phase
        s.positionMs = position
        s.durationMs = duration
        return s
    }

    /// The engine reports every 250 ms: the timeline moves between reports,
    /// but never more than a second ahead of the last one, so a stalled engine
    /// shows a stopped timeline.
    @Test func clockNeverRunsMoreThanASecondAhead() {
        var clock = PlaybackClock()
        clock.apply(state: state(.playing, at: 10_000), now: .seconds(100))
        #expect(clock.basePos == 10_000)
        #expect(clock.baseAt == .seconds(100))
        #expect(clock.position(now: .seconds(100) + .milliseconds(250)) == 10_250)
        #expect(clock.position(now: .seconds(101)) == 11_000)
        #expect(clock.position(now: .seconds(160)) == 11_000, "at most 1 s ahead")

        clock.apply(state: state(.paused, at: 10_500), now: .seconds(160))
        #expect(clock.position(now: .seconds(170)) == 10_500, "stopped outside the playing phase")

        clock.apply(state: state(.playing, at: 599_800), now: .seconds(200))
        #expect(clock.position(now: .seconds(201)) == 600_000, "never past the duration")

        clock.apply(state: state(.buffering, at: 1_000, duration: nil), now: .seconds(300))
        #expect(clock.position(now: .seconds(301)) == 1_000)
        #expect(clock.durationMs == 600_000, "a state without a duration keeps the known one")
    }

    /// State events also come from volume / mute changes with a position up
    /// to 250 ms old: while playing, they never step the timeline back.
    @Test func staleBackstepIsIgnoredWhilePlaying() {
        var clock = PlaybackClock()
        clock.apply(state: state(.playing, at: 10_000), now: .seconds(1))
        // 400 ms later the timeline shows 10 400; a report says 10 200.
        clock.apply(state: state(.playing, at: 10_200), now: .seconds(1) + .milliseconds(400))
        #expect(clock.basePos == 10_400, "a backstep of less than 500 ms is stale")
        // A real seek back (more than 500 ms) is followed.
        clock.apply(state: state(.playing, at: 2_000), now: .seconds(2))
        #expect(clock.basePos == 2_000)
        // Not playing before: the report is taken as is.
        clock.apply(state: state(.paused, at: 2_000), now: .seconds(3))
        clock.apply(state: state(.playing, at: 1_800), now: .seconds(3))
        #expect(clock.basePos == 1_800)
        // Paused now: a backstep is followed.
        clock.apply(state: state(.playing, at: 5_000), now: .seconds(4))
        clock.apply(state: state(.paused, at: 4_900), now: .seconds(4) + .milliseconds(200))
        #expect(clock.basePos == 4_900)
    }

    /// The optimistic seek: the timeline jumps at once, within the title.
    @Test func seekJumpsAtOnceWithinTheTitle() {
        var clock = PlaybackClock()
        clock.apply(state: state(.playing, at: 10_000), now: .zero)
        clock.seek(to: 900_000, now: .seconds(1))
        #expect(clock.basePos == 600_000)
        #expect(clock.baseAt == .seconds(1))
        clock.seek(to: -5_000, now: .seconds(2))
        #expect(clock.basePos == 0)
        var unknown = PlaybackClock()
        unknown.seek(to: 42_000, now: .zero)
        #expect(unknown.basePos == 42_000, "no duration: no upper bound")
    }
}
