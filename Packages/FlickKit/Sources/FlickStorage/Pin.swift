import FlickCore
import Foundation
import Sodium

// Profile PINs (port of DESK `crates/storage/src/pin.rs`): a local lock, like a
// streaming service's profile PIN, not protection against someone with access
// to the session's files. Hashed with Argon2id (libsodium through swift-sodium);
// failures slow down after five attempts.
//
// Hashing takes tens of milliseconds: callers run it off the main actor.

public enum PIN {
    /// The desktop's `Argon2::default()`: m = 19456 KiB, t = 2, p = 1 (Argon2id v19).
    static let opsLimit = 2
    static let memLimit = 19456 * 1024

    /// The PHC string for a 4-digit PIN: `$argon2id$v=19$m=19456,t=2,p=1$…`.
    public static func hash(_ pin: String) throws(FlickError) -> String {
        // Bytes, not characters: full-width digits are not PINs.
        guard pin.utf8.count == 4, pin.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
            throw .invalid(FlickCode.profPinFormat.tag("A PIN is exactly 4 digits."))
        }
        guard let hash = hashForTesting(pin, ops: opsLimit, mem: memLimit) else {
            throw .other(FlickCode.profPinHash.tag("Flick could not protect the PIN (not enough memory). Try again."))
        }
        return hash
    }

    /// Parameters come from the string, so any valid Argon2id PHC hash verifies.
    public static func verify(hash: String, pin: String) -> Bool {
        Sodium().pwHash.strVerify(hash: hash, passwd: Array(pin.utf8))
    }

    /// `hash` with explicit cost, without the PIN format rule.
    static func hashForTesting(_ pin: String, ops: Int, mem: Int) -> String? {
        Sodium().pwHash.str(passwd: Array(pin.utf8), opsLimit: ops, memLimit: mem)
    }
}

/// Failure counter with growing lockout: 30 s at the 5th, 60 s at the 6th, 300 s after.
public struct PinGuard: Sendable {
    private var failures = 0
    private var lockedUntil: ContinuousClock.Instant?

    public init() {}

    /// `nil` = open; otherwise the wait left.
    public func check(now: ContinuousClock.Instant) -> Duration? {
        guard let lockedUntil, lockedUntil > now else { return nil }
        return lockedUntil - now
    }

    public mutating func fail(now: ContinuousClock.Instant) {
        failures += 1
        let seconds: Int
        switch failures {
        case ...4: return
        case 5: seconds = 30
        case 6: seconds = 60
        default: seconds = 300
        }
        lockedUntil = now + .seconds(seconds)
    }

    public mutating func succeed() {
        self = PinGuard()
    }
}

extension PIN {
    private static func locked(_ wait: Duration) -> FlickError {
        .pinLocked(max(1, Int(wait.components.seconds)))
    }

    /// `hash` is the profile's PIN (nil = open). Counts failures in `guard`; no PIN
    /// typed (`given == nil`) is a prompt, not an attempt.
    public static func checkPIN(hash: String?, given: String?, guard guardState: inout PinGuard, now: ContinuousClock.Instant) throws(FlickError) {
        guard let hash else { return }
        if let wait = guardState.check(now: now) { throw locked(wait) }
        guard let given else { throw .wrongPin }
        if verify(hash: hash, pin: given) {
            guardState.succeed()
            return
        }
        guardState.fail(now: now)
        if let wait = guardState.check(now: now) { throw locked(wait) }
        throw .wrongPin
    }

    /// Turning multi-user off, or changing where profiles come from, would let anyone
    /// past the PINs (the implicit profile sees everything).
    private static func isSensitive(_ config: ProfilesConfig, enabled: Bool, mode: ProfileMode) -> Bool {
        config.enabled && (!enabled || mode != config.mode)
    }

    /// A sensitive change needs the PIN of one protected profile, when there is one.
    public static func authorizeConfigChange(_ config: ProfilesConfig, enabled: Bool, mode: ProfileMode, pin: String?) throws(FlickError) {
        let hashes = config.profiles.compactMap(\.pin)
        guard isSensitive(config, enabled: enabled, mode: mode), !hashes.isEmpty else { return }
        guard let pin, hashes.contains(where: { verify(hash: $0, pin: pin) }) else { throw .wrongPin }
    }

    /// Like `authorizeConfigChange`, but counts failures in `guard` so config changes
    /// cannot brute-force a profile PIN; a locked guard does not block a change that
    /// needs no PIN at all.
    public static func authorizeConfigChangeGuarded(
        _ config: ProfilesConfig, enabled: Bool, mode: ProfileMode, pin: String?,
        guard guardState: inout PinGuard, now: ContinuousClock.Instant
    ) throws(FlickError) {
        let hashes = config.profiles.compactMap(\.pin)
        guard isSensitive(config, enabled: enabled, mode: mode), !hashes.isEmpty else { return }
        if let wait = guardState.check(now: now) { throw locked(wait) }
        guard let pin else { throw .wrongPin }
        if hashes.contains(where: { verify(hash: $0, pin: pin) }) {
            guardState.succeed()
            return
        }
        guardState.fail(now: now)
        if let wait = guardState.check(now: now) { throw locked(wait) }
        throw .wrongPin
    }
}
