#if !os(tvOS)
/// Full-jitter back-off between download retries: `random(0, min(60 s, 1 s · 2ⁿ))`.
/// Port of `backoff` in `DESK/crates/flickdd/src/engine.rs`; the random part
/// comes in as `unit`, so a test can pin it.
public enum DownloadBackoff {
    /// `unit` in `[0, 1)`, usually `Double.random(in: 0..<1)`.
    public static func delay(failures n: Int, unit: Double) -> Duration {
        let cap = min(60_000, 1000 << min(max(n, 0), 16))
        let u = unit.isFinite ? min(max(unit, 0), 1) : 0
        return .milliseconds(Int(Double(cap) * u))
    }
}
#endif
