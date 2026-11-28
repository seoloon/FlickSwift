import FlickCore
import Foundation
import Network

// Flick Server invitation links: one string that carries the server's address
// and the key its users sign in with. Port of `DESK/crates/flickserver/src/invite.rs`.
//
//     flickserver://<host>[:<port>][/<prefix>]/?v=1&tls=<0|1>#k=<base64url(kid:server_id:secret)>
//
// `<prefix>` is the path under which a reverse proxy serves the server
// (`/services`); every API path is appended to the base URL, prefix included.
// Links from before the rename (`flicksync://`) are still read, and written
// back as `flickserver://`.
//
// The key sits in the fragment so it is never sent over HTTP nor seen by a
// proxy. The link **is** a secret: it is kept in the Keychain and nothing here
// prints it. The parser is written by hand because a generic URL parser treats
// an unknown scheme's fragment differently from one library to the next.

public enum InviteError: Error, Equatable, Sendable {
    case notAnInvitation, missingKey, badKey, badAddress, badPath, badVersion, unsupportedVersion, badTLS

    /// What to tell the person who pasted the link.
    public var message: String {
        switch self {
        case .notAnInvitation: "This isn't a Flick Server invitation link."
        case .unsupportedVersion: "This link comes from a newer version of Flick Server. Update Flick."
        case .missingKey, .badKey: "The link is incomplete: copy it again in full."
        case .badAddress, .badPath, .badVersion, .badTLS: "The link is damaged: copy it again in full, or ask for a new one."
        }
    }

    /// `invite_code` in `DESK/app/src/flickserver.rs`.
    public var code: Code {
        switch self {
        case .notAnInvitation: FlickCode.linkNotInvitation
        case .unsupportedVersion: FlickCode.linkNewer
        case .missingKey, .badKey: FlickCode.linkIncomplete
        case .badAddress, .badPath, .badVersion, .badTLS: FlickCode.linkDamaged
        }
    }
}

public struct Invitation: Sendable, CustomStringConvertible {
    static let scheme = "flickserver://"
    /// What links were called before the server had a name of its own.
    static let legacyScheme = "flicksync://"
    static let version = "1"

    /// Lower-case `host[:port]`, without the prefix; an IPv6 host keeps its brackets.
    public let host: String
    /// Path prefix of a reverse proxy: empty, or `/seg[/seg…]` without a trailing slash.
    let prefix: String
    public let tls: Bool
    public let key: SigningKey

    public static func parse(_ s: String) throws(InviteError) -> Invitation {
        // Copy-paste brings spaces and line breaks along.
        let s = Substring(s.trimmingCharacters(in: .whitespacesAndNewlines))
        let rest: Substring
        if s.hasPrefix(scheme) {
            rest = s.dropFirst(scheme.count)
        } else if s.hasPrefix(legacyScheme) {
            rest = s.dropFirst(legacyScheme.count)
        } else {
            throw .notAnInvitation
        }
        guard case let (before, fragment)? = cut(rest, at: "#") else { throw .missingKey }
        let (location, query) = cut(before, at: "?") ?? (before, "")
        var authority = location
        var prefix = ""
        if case let (a, path)? = cut(location, at: "/") {
            authority = a
            prefix = try normalizePrefix(path)
        }
        let host = try normalizeAuthority(authority)

        guard let v = param(query, "v") else { throw .badVersion }
        guard v == version else { throw .unsupportedVersion }
        let tls: Bool
        switch param(query, "tls") {
        case "1"?: tls = true
        case "0"?: tls = false
        default: throw .badTLS
        }
        guard let k = param(fragment, "k") else { throw .missingKey }
        guard let raw = base64URLDecode(k), let text = String(data: raw, encoding: .utf8) else { throw .badKey }
        let key: SigningKey
        do throws(KeyError) { key = try SigningKey.parse(text) } catch { throw .badKey }
        return Invitation(host: host, prefix: prefix, tls: tls, key: key)
    }

    /// The canonical link, to store or compare. A secret.
    public var link: String {
        "\(Self.scheme)\(host)\(prefix)/?v=\(Self.version)&tls=\(tls ? 1 : 0)#k=\(base64URL(Data(key.expose().utf8)))"
    }

    /// `host[:port][/prefix]`: what the server is called, safe to show.
    public var address: String { host + prefix }

    /// REST base, prefix included. It ends with `/`, so that joining `api/v1/…`
    /// to it keeps the prefix (`https://flick.example.com/sync/`).
    public var baseURL: URL {
        // The authority and the prefix were validated at parse time, so this cannot fail.
        URL(string: "\(tls ? "https" : "http")://\(host)\(prefix)/") ?? URL(string: "http://invalid/")!
    }

    /// Plain HTTP to a host that is not on a local network: tokens would cross
    /// the Internet in the clear.
    public var isInsecureRemote: Bool { !tls && !Self.isLocal(host) }

    /// The link names this very machine (`localhost`, `127.x`, `::1`, `0.0.0.0`): what a
    /// Flick Server writes when no public URL is set. No other device can reach it.
    public var isLoopback: Bool {
        let h = (baseURL.host() ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return h == "localhost" || h.hasSuffix(".localhost") || h.hasPrefix("127.") || h == "::1" || h == "0.0.0.0"
    }

    /// The address and the TLS setting only: the link and its key stay out.
    public var description: String { "Invitation(\(address), tls: \(tls))" }
}

/// What the interface may know of the saved invitation: never the link nor the key.
public struct InvitationInfo: Equatable, Sendable {
    public let address: String
    public let tls: Bool
    public let insecureRemote: Bool
    /// `Invitation.isLoopback`.
    public let loopback: Bool

    public init(address: String, tls: Bool, insecureRemote: Bool, loopback: Bool = false) {
        self.address = address
        self.tls = tls
        self.insecureRemote = insecureRemote
        self.loopback = loopback
    }

    public init(_ invitation: Invitation) {
        self.init(address: invitation.address, tls: invitation.tls, insecureRemote: invitation.isInsecureRemote, loopback: invitation.isLoopback)
    }
}

// MARK: Parsing helpers

/// `s` split at the first `c`, like `str::split_once` (a scalar, never a whole grapheme).
private func cut(_ s: Substring, at c: Unicode.Scalar) -> (Substring, Substring)? {
    guard let i = s.unicodeScalars.firstIndex(of: c) else { return nil }
    return (s[..<i], s[s.unicodeScalars.index(after: i)...])
}

/// Value of `name` in an `a=1&b=2` list.
private func param(_ text: Substring, _ name: String) -> Substring? {
    text.split(separator: "&", omittingEmptySubsequences: false)
        .lazy.compactMap { cut($0, at: "=") }
        .first { $0.0 == name }?.1
}

/// Four dotted decimal octets without leading zeros: the only form Rust's `Ipv4Addr`
/// reads (`Network` may also take `10.1` or `010.0.0.1`, inet_aton style).
private func isStrictIPv4(_ s: Substring) -> Bool {
    let parts = s.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 4 && parts.allSatisfy { p in
        (1...3).contains(p.utf8.count)
            && p.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
            && (p == "0" || !p.hasPrefix("0"))
            && (Int(p) ?? 256) <= 255
    }
}

private func validPort(_ p: Substring) -> Bool {
    !p.isEmpty && p.utf8.count <= 5 && p.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        && Int(p).map { (1...65535).contains($0) } == true
}

extension Invitation {
    /// The path after the authority (`""`, `"sync/"`, `"sync"`, `"a/b/"`) as a
    /// prefix: empty, or `/a/b`. Segments are `A-Za-z0-9 - . _ ~`, never empty,
    /// `.` or `..`; at most one trailing slash.
    static func normalizePrefix(_ path: Substring) throws(InviteError) -> String {
        // `path` follows the first slash: `"/"` would be an empty segment (`host//`).
        if path == "/" { throw .badPath }
        let path = path.hasSuffix("/") ? path.dropLast() : path
        if path.isEmpty { return "" }
        let segmentOK = { (s: Substring) in
            !s.isEmpty && s != "." && s != ".."
                && s.utf8.allSatisfy { isASCIIAlphanumeric($0) || "-._~".utf8.contains($0) }
        }
        guard path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy(segmentOK) else { throw .badPath }
        return "/\(path)"
    }

    /// Lower-cases and checks `host[:port]` (`[v6]` in brackets).
    static func normalizeAuthority(_ authority: Substring) throws(InviteError) -> String {
        let authority = authority.lowercased()
        if authority.hasPrefix("[") {
            // `%` would let `Network` accept a zone (`fe80::1%en0`) the desktop refuses.
            guard case let (inner, after)? = cut(authority.dropFirst(), at: "]"), !inner.contains("%"),
                  IPv6Address(String(inner)) != nil
            else { throw .badAddress }
            guard after.isEmpty || (after.hasPrefix(":") && validPort(after.dropFirst())) else { throw .badAddress }
            return authority
        }
        let parts = cut(authority[...], at: ":")
        let host = parts?.0 ?? authority[...]
        let port = parts?.1
        let nameOK = !host.isEmpty
            && host.utf8.count <= 253
            && !host.hasPrefix(".") && !host.hasPrefix("-")
            && !host.hasSuffix(".") && !host.hasSuffix("-")
            && host.utf8.allSatisfy { isASCIIAlphanumeric($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") }
        if !nameOK || port.map({ !validPort($0) }) == true { throw .badAddress }
        return authority
    }

    /// A host on this machine or a private network (plain HTTP is fine there).
    static func isLocal(_ authority: String) -> Bool {
        if authority.hasPrefix("[") {
            guard case let (inner, _)? = cut(authority.dropFirst(), at: "]"), let v6 = IPv6Address(String(inner)) else { return false }
            let b = Array(v6.rawValue)
            let first = UInt16(b[0]) << 8 | UInt16(b[1])
            // Loopback, unique local `fc00::/7`, link local `fe80::/10`.
            return v6.isLoopback || first & 0xfe00 == 0xfc00 || first & 0xffc0 == 0xfe80
        }
        let host = cut(authority[...], at: ":")?.0 ?? authority[...]
        if isStrictIPv4(host), let v4 = IPv4Address(String(host)) {
            let b = Array(v4.rawValue)
            let isPrivate = b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
            return isPrivate || b[0] == 127 || (b[0] == 169 && b[1] == 254)
        }
        // A bare name ("nas") only resolves on the local network.
        return !host.contains(".") || host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa")
    }
}
