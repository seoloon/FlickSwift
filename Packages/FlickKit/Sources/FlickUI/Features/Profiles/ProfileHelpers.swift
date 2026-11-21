import Foundation
import FlickCore

/// Why a PIN was refused (`pinError` of `lib/profiles.ts`).
enum PinError: Hashable, Sendable {
    case wrong
    case locked(Int)
}

/// What a PIN submission came to (`PinResult` of `PinPad.tsx`).
enum PinResult: Hashable, Sendable {
    case ok
    case wrong
    case locked(Int)
}

extension PinResult {
    /// A refused PIN, as the pad shows it.
    init(_ error: PinError) {
        switch error {
        case .wrong: self = .wrong
        case .locked(let seconds): self = .locked(seconds)
        }
    }
}

/// What comes up while entering a profile, in this order.
enum PickStage: Int, CaseIterable, Sendable {
    case pin, plexPin, signIn, loading
}

/// The pure helpers the profile screens share (port of `lib/profiles.ts`).
enum ProfileHelpers {
    /// The first letter of up to two words, upper-cased; "?" for no name.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return "?" }
        return words.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }

    /// The profile in use, multi-user on.
    static func activeCard(_ state: ProfilesState) -> ProfileCard? {
        guard state.enabled, let active = state.active else { return nil }
        return state.profiles.first { $0.id == active }
    }

    static func visibleProfiles(_ cards: [ProfileCard]) -> [ProfileCard] {
        cards.filter { !$0.hidden }
    }

    /// Whether "Who's watching?" has anyone to offer: a visible profile with an account.
    static func anyPickable(_ cards: [ProfileCard]) -> Bool {
        visibleProfiles(cards).contains { !$0.accounts.isEmpty }
    }

    static func needsPlexPin(_ card: ProfileCard) -> Bool {
        card.accounts.contains(where: \.plexPin)
    }

    static func pendingSignIns(_ card: ProfileCard) -> [ProfileAccount] {
        card.accounts.filter { $0.state == .pending && $0.kind == .jellyfin && $0.needsPassword }
    }

    static func accountTitle(_ account: ProfileAccount) -> String {
        let base = "\(account.userName) on \(account.serverName) (\(account.kind == .plex ? "Plex" : "Jellyfin"))"
        switch account.state {
        case .disabled: return L("\(base) · off")
        case .pending: return L("\(base) · sign-in needed")
        case .offline: return L("\(base) · offline")
        case .connected: return base
        }
    }

    static func pinError(_ error: any Error) -> PinError? {
        switch error as? FlickError {
        case .wrongPin: .wrong
        case .pinLocked(let seconds): .locked(seconds)
        default: nil
        }
    }

    /// What comes after `after` when entering `card`: Flick PIN, Plex PIN, sign-ins, then load.
    static func nextStage(_ card: ProfileCard, after: PickStage?) -> PickStage {
        func needed(_ stage: PickStage) -> Bool {
            switch stage {
            case .pin: card.locked
            case .plexPin: needsPlexPin(card)
            case .signIn: !pendingSignIns(card).isEmpty
            case .loading: true
            }
        }
        let from = after.map { $0.rawValue + 1 } ?? 0
        return PickStage.allCases.dropFirst(from).first(where: needed) ?? .loading
    }

    /// The three stops of `avatarGradient`: the colour 80 % with white, the colour, the colour 55 % with black.
    static func gradientStops(for hex: String) -> [RGBA] {
        let c = rgb(hex)
        func mix(_ a: Double, with other: Double, amount: Double) -> Double { a * amount + other * (1 - amount) }
        return [
            RGBA(r: mix(c.0, with: 1, amount: 0.8), g: mix(c.1, with: 1, amount: 0.8), b: mix(c.2, with: 1, amount: 0.8), a: 1),
            RGBA(r: c.0, g: c.1, b: c.2, a: 1),
            RGBA(r: mix(c.0, with: 0, amount: 0.55), g: mix(c.1, with: 0, amount: 0.55), b: mix(c.2, with: 0, amount: 0.55), a: 1),
        ]
    }

    /// "#rrggbb" as 0…1 sRGB; mid grey when it is not one.
    private static func rgb(_ hex: String) -> (Double, Double, Double) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return (0.64, 0.64, 0.64) }
        return (Double((value >> 16) & 0xff) / 255, Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255)
    }
}
