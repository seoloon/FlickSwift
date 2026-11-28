import Foundation

/// Maps the server's wall clock onto the local monotonic clock using ping/pong
/// samples (lowest RTT wins) and smooths the RTT. Port of `ClockSync` in
/// `DESK/crates/flicksync/src/sync.rs`.
///
/// Every local time is monotonic milliseconds; the server's timestamps only
/// reach playback through this offset, so system clock changes cannot move it.
public struct ClockSync: Sendable {
    private static let maxSamples = 8
    /// `(rtt, offset)`, oldest first.
    private var samples: [(rtt: Double, offset: Double)] = []
    private var smoothedRTT: Double?

    public init() {}

    /// `sentAt`/`receivedAt`: local monotonic ms around the ping.
    public mutating func record(sentAt: Double, receivedAt: Double, serverTime: Double) {
        let rtt = receivedAt - sentAt
        guard rtt.isFinite, rtt >= 0 else { return }
        let offset = serverTime - (sentAt + rtt / 2)
        if samples.count == Self.maxSamples { samples.removeFirst() }
        samples.append((rtt, offset))
        // One bad measurement must not swing the estimate: EMA, small gain.
        smoothedRTT = smoothedRTT.map { $0 * 0.8 + rtt * 0.2 } ?? rtt
    }

    public var hasEstimate: Bool { !samples.isEmpty }

    public var rttMs: Double? { smoothedRTT }

    /// Offset of the lowest-RTT sample (least asymmetric path error).
    public var offsetMs: Double { samples.min { $0.rtt < $1.rtt }?.offset ?? 0 }

    public func serverNow(_ localNow: Double) -> Double { localNow + offsetMs }
}
