import Foundation

extension ContinuousClock.Instant {
    /// Whole milliseconds since this instant (a server's answer time).
    var millisecondsElapsed: Int {
        let elapsed = duration(to: .now)
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}
