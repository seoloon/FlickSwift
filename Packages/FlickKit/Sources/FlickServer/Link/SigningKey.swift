import Foundation

// The signing key of a Flick Server. Port of `DESK/crates/flickserver/src/key.rs`.
//
// The server trusts a short-lived JWT signed with the key of an invitation
// link (see `Invitation`). The key lives in the Keychain, inside the link.

/// The text is not a `kid:server_id:secret` key.
public struct KeyError: Error, Equatable, Sendable {
    public var message: String { "not a valid server key" }
}

/// `kid:server_id:secret`, the same shape the server's `FLICKSYNC_AUTH_KEYS` uses.
public struct SigningKey: Sendable, CustomStringConvertible, CustomReflectable {
    public let kid: String
    public let serverID: String
    /// A secret: never log it, never show it.
    let secret: String

    /// Shortest secret a FlickSync server accepts.
    static let minSecretLength = 32

    /// Parses `kid:server_id:secret` under the server's own rules (the secret is
    /// everything after the second colon).
    public static func parse(_ s: String) throws(KeyError) -> SigningKey {
        let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, validIdent(parts[0]), validIdent(parts[1]), parts[2].utf8.count >= minSecretLength else {
            throw KeyError()
        }
        return SigningKey(kid: String(parts[0]), serverID: String(parts[1]), secret: String(parts[2]))
    }

    /// `kid:server_id:secret`, to store or encode. A secret: never log it.
    func expose() -> String {
        "\(kid):\(serverID):\(secret)"
    }

    public var description: String {
        "SigningKey(kid: \(kid), serverID: \(serverID), …)"
    }

    /// `dump` and `Mirror` never see the secret (an `Invitation` holding the key included).
    public var customMirror: Mirror {
        Mirror(self, children: ["kid": kid, "serverID": serverID, "secret": "…"])
    }

    /// What FlickSync accepts in a `kid` or `server_id`.
    static func validIdent(_ s: Substring) -> Bool {
        !s.isEmpty && s.utf8.count <= 128 && s.utf8.allSatisfy(isIdentByte)
    }
}

/// `A-Z a-z 0-9 - _ . : @`: the characters FlickSync accepts in an identifier.
func isIdentByte(_ b: UInt8) -> Bool {
    isASCIIAlphanumeric(b) || ".-_:@".utf8.contains(b)
}

func isASCIIAlphanumeric(_ b: UInt8) -> Bool {
    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b)
        || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b)
        || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b)
}
