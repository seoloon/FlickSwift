import Foundation

// The synchronization engine: pure and deterministic (no I/O, no timers, no UI,
// no WebSocket). Port of `DESK/crates/flicksync/src/sync.rs`. Time is injected
// (local monotonic milliseconds), so tests move a number instead of sleeping.
//
// Three kinds of state are kept apart on purpose:
// - server state: the canonical `PlaybackSnapshot` (+ sequence),
// - local state: what the player reports (`LocalPlayback`),
// - derived state: drift and the correction chosen (`Evaluation`).
//
// The room's playback rate is the user's rate: a drift correction is a
// temporary multiplier around it and never overwrites it.

/// Drift thresholds and timings (desktop values).
public struct SyncConfig: Equatable, Sendable {
    /// Below this, nothing is done.
    public var ignoreMs: Double = 100
    /// Up to this, a subtle rate adjustment.
    public var gentleMs: Double = 500
    /// Up to this, a stronger rate adjustment; beyond it, a hard seek.
    public var strongMs: Double = 1500
    public var gentleMultiplier: Double = 0.02
    public var strongMultiplier: Double = 0.05
    /// Minimum time between two hard seeks.
    public var seekCooldownMs: Double = 3000
    /// Drift that justifies an immediate seek after play/pause/seek/media
    /// change/reconnect, where waiting for a slow rate correction would be visible.
    public var immediateSeekMs: Double = 250
    /// Local evaluation period.
    public var tickMs: Double = 400
    /// `sync_report` period while playing.
    public var reportIntervalMs: Double = 5000

    public init() {}
}

/// Where a local playback change comes from. Only `.user` is ever sent to the
/// room: everything else would feed back.
public enum PlaybackOrigin: Sendable {
    case user, remoteSync, internalCorrection
}

public enum LocalIntent: Equatable, Sendable {
    case play
    case pause(position: Double)
    case seek(position: Double)
    case rate(rate: Double)
}

/// What the player reports right now.
public struct LocalPlayback: Equatable, Sendable {
    /// The shared media is loaded and ready.
    public var ready: Bool
    public var position: Double
    public var paused: Bool
    public var buffering: Bool
    /// Effective speed currently applied by the player.
    public var rate: Double

    public init(ready: Bool, position: Double, paused: Bool, buffering: Bool, rate: Double) {
        self.ready = ready
        self.position = position
        self.paused = paused
        self.buffering = buffering
        self.rate = rate
    }
}

public enum PlayerAction: Equatable, Sendable {
    case seek(Double)
    /// Effective speed (room rate × correction multiplier).
    case setRate(Double)
    case play
    case pause
}

/// Derived state, for the debug panel.
public struct Evaluation: Equatable, Sendable {
    public var actions: [PlayerAction] = []
    public var canonicalPosition: Double = 0
    /// Positive: local is ahead.
    public var driftMs: Double = 0
    public var multiplier: Double = 1
}

public enum Applied: Sendable {
    case accepted
    /// Older than what was already applied: ignored.
    case stale
}

public struct SyncEngine: Sendable {
    private struct ServerRate { var rate: Double; var until: Double }

    public let config: SyncConfig
    public var clock = ClockSync()
    public private(set) var snapshot: PlaybackSnapshot?
    public private(set) var lastSequence: UInt64 = 0
    private var duration: Double?
    /// Set by an accepted non-heartbeat state: seek right away if needed.
    private var immediate = false
    /// Buffering just ended: resynchronize now.
    private var resyncAfterBuffering = false
    private var wasBuffering = false
    private var correcting = false
    private var lastSeekAt: Double?
    private var serverRate: ServerRate?
    /// Debug/derived multiplier last applied.
    public private(set) var multiplier: Double = 1

    public init(config: SyncConfig = SyncConfig()) {
        self.config = config
    }

    public mutating func setDuration(_ secs: Double?) {
        duration = secs.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// Forgets the room (leave, close): the next room starts from scratch.
    public mutating func reset() {
        let kept = clock
        self = SyncEngine(config: config)
        clock = kept
    }

    /// Join, reconnect, media ready: land on the canonical position now.
    public mutating func resyncNow() {
        immediate = true
    }

    /// A new media was selected or the room (re)joined: sequence ordering is
    /// kept, the transient correction state is not.
    public mutating func mediaChanged() {
        correcting = false
        serverRate = nil
        multiplier = 1
        lastSeekAt = nil
    }

    /// Accepts a canonical snapshot unless it is stale. `heartbeat` states
    /// (periodic `sync_state`) do not trigger an immediate seek.
    public mutating func applySnapshot(_ snap: PlaybackSnapshot, heartbeat: Bool) -> Applied {
        if snap.sequence < lastSequence { return .stale }
        let changed = snapshot.map { $0.sequence != snap.sequence } ?? true
        lastSequence = snap.sequence
        snapshot = snap
        if changed && !heartbeat {
            immediate = true
            // A new canonical command supersedes a pending server-requested rate.
            serverRate = nil
        }
        return .accepted
    }

    /// Applies a server `sync_correction` to one participant. Stale ones are ignored.
    public mutating func applyCorrection(_ c: Correction, now: Double) -> Applied {
        switch c {
        case let .adjustRate(rate, durationMs, sequence):
            if sequence < lastSequence { return .stale }
            serverRate = ServerRate(rate: rate, until: now + durationMs)
        case let .seek(_, sequence):
            if sequence < lastSequence { return .stale }
            // Handled by the caller as a one-shot seek action; keep the cooldown honest.
            lastSeekAt = now
        }
        return .accepted
    }

    /// Expected canonical position at local time `now`.
    public func canonicalPosition(now: Double) -> Double? {
        guard let s = snapshot else { return nil }
        let pos = switch s.state {
        case .paused: s.position
        case .playing: s.position + max(clock.serverNow(now) - s.serverTime, 0) / 1000 * s.rate
        }
        return max(duration.map { min(pos, $0) } ?? pos, 0)
    }

    public var roomRate: Double { snapshot?.rate ?? 1 }

    /// Decides what the player must do to follow the room. Called every
    /// `tickMs` and right after any accepted canonical change.
    public mutating func evaluate(_ local: LocalPlayback, now: Double) -> Evaluation {
        var ev = Evaluation()
        guard let snap = snapshot else { return ev }
        let expected = canonicalPosition(now: now) ?? snap.position
        ev.canonicalPosition = expected
        ev.driftMs = (local.position - expected) * 1000

        // Not loaded yet, or buffering: the room goes on without us. We only
        // remember to resynchronize once the player is back.
        if !local.ready { return ev }
        if local.buffering {
            wasBuffering = true
            return ev
        }
        if wasBuffering {
            wasBuffering = false
            resyncAfterBuffering = true
        }

        let drift = ev.driftMs
        let size = abs(drift)
        let seekAllowed = lastSeekAt.map { now - $0 >= config.seekCooldownMs } ?? true

        switch snap.state {
        case .paused:
            if !local.paused { ev.actions.append(.pause) }
            if size >= config.ignoreMs && (immediate || seekAllowed) {
                ev.actions.append(.seek(expected))
                lastSeekAt = now
            }
            if abs(local.rate - snap.rate) > 1e-3 { ev.actions.append(.setRate(snap.rate)) }
            correcting = false
            multiplier = 1
        case .playing:
            if local.paused { ev.actions.append(.play) }
            let force = immediate || resyncAfterBuffering
            let hard = size >= config.strongMs || (force && size >= config.immediateSeekMs)
            if hard && (force || seekAllowed) {
                ev.actions.append(.seek(expected))
                lastSeekAt = now
                correcting = false
                multiplier = 1
            } else {
                ev.multiplier = rateMultiplier(drift: drift, size: size, hardButCoolingDown: hard)
                multiplier = ev.multiplier
            }
            let target = targetRate(roomRate: snap.rate, multiplier: ev.multiplier, now: now)
            if abs(local.rate - target) > 1e-3 { ev.actions.append(.setRate(target)) }
        }
        immediate = false
        resyncAfterBuffering = false
        return ev
    }

    /// Hysteresis: once correcting, keep going until clearly back in sync.
    private mutating func rateMultiplier(drift: Double, size: Double, hardButCoolingDown: Bool) -> Double {
        let stopBelow = config.ignoreMs / 2
        if size < stopBelow || (!correcting && size < config.ignoreMs) {
            correcting = false
            return 1
        }
        correcting = true
        let amount = hardButCoolingDown || size >= config.gentleMs ? config.strongMultiplier : config.gentleMultiplier
        // Ahead: slow down. Behind: speed up.
        return drift > 0 ? 1 - amount : 1 + amount
    }

    private mutating func targetRate(roomRate: Double, multiplier: Double, now: Double) -> Double {
        let range = SyncProtocol.rateRange
        if let sr = serverRate {
            if now < sr.until { return min(max(sr.rate, range.lowerBound), range.upperBound) }
            serverRate = nil
        }
        return min(max(roomRate * multiplier, range.lowerBound), range.upperBound)
    }

    /// The only way a local change becomes a room command. Remote and internal
    /// changes never are: that is what prevents feedback loops.
    public func outbound(origin: PlaybackOrigin, intent: LocalIntent) -> ClientMessage? {
        guard origin == .user else { return nil }
        let sequence: UInt64? = lastSequence
        let message: ClientMessage = switch intent {
        case .play: .play(position: nil, sequence: sequence)
        case let .pause(position): .pause(position: position, sequence: sequence)
        case let .seek(position): .seek(position: position, sequence: sequence)
        case let .rate(rate): .rate(rate: rate, sequence: sequence)
        }
        return message
    }

    /// Periodic `sync_report`. Silent while buffering or not ready.
    public func report(_ local: LocalPlayback) -> ClientMessage? {
        guard local.ready, !local.buffering, let snap = snapshot else { return nil }
        return .syncReport(position: local.position, sequence: lastSequence,
                           state: local.paused ? .paused : snap.state, buffering: false, rttMs: clock.rttMs)
    }
}
