#if !os(tvOS)
import Testing
@testable import FlickServer

// Port of DESK `crates/flickdd/src/engine.rs` `backoff_is_capped_and_jittered`.
@Suite struct DownloadBackoffTests {
    static func backoff(_ n: Int) -> Duration { DownloadBackoff.delay(failures: n, unit: Double.random(in: 0..<1)) }

    @Test func backoffIsCappedAndJittered() {
        for n in 0..<40 {
            #expect(Self.backoff(n) <= .seconds(60), "n = \(n)")
        }
        #expect(Self.backoff(0) <= .seconds(1))
        #expect(Self.backoff(3) <= .seconds(8))
        let spread = Set((0..<30).map { _ in Self.backoff(6) })
        #expect(spread.count > 5, "full jitter must vary")
        // The cap itself: 1 s · 2ⁿ up to 60 s, with the random part pinned.
        #expect(DownloadBackoff.delay(failures: 3, unit: 0.5) == .milliseconds(4000))
        #expect(DownloadBackoff.delay(failures: 6, unit: 0.5) == .milliseconds(30_000))
        #expect(DownloadBackoff.delay(failures: 40, unit: 0.5) == .milliseconds(30_000))
    }
}
#endif
