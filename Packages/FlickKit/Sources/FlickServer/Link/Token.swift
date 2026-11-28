import CryptoKit
import Foundation

// The short-lived JWTs minted from a server's signing key. Port of `mint_token`
// and `sanitize_user_id` in `DESK/crates/flickserver/src/key.rs`.

/// The identity a token is minted for.
public struct Identity: Sendable {
    /// Becomes the participant id (`[A-Za-z0-9._:@-]`, at most 128 characters).
    public var userID: String
    public var displayName: String

    public init(userID: String, displayName: String) {
        self.userID = userID
        self.displayName = displayName
    }
}

public enum Token {
    /// Keeps only the characters the server accepts in `sub`.
    public static func sanitizeUserID(_ s: String) -> String {
        // Every non-ASCII character is made of bytes >= 0x80, so filtering bytes drops it whole.
        let cleaned = String(decoding: s.utf8.filter(isIdentByte).prefix(128), as: UTF8.self)
        return cleaned.isEmpty ? "flick" : cleaned
    }

    /// HS256 JWT with the claims FlickSync requires. `now` and `ttl` in seconds
    /// (wall clock on purpose: a JWT `exp` is a wall-clock claim).
    public static func mint(key: SigningKey, who: Identity, ttl: Int, now: Int) -> String {
        let header = Header(alg: "HS256", typ: "JWT", kid: key.kid)
        let claims = Claims(
            sub: sanitizeUserID(who.userID),
            serverID: key.serverID,
            aud: "flicksync",
            // 64 characters as the desktop counts them (Unicode scalars).
            name: String(String.UnicodeScalarView(who.displayName.unicodeScalars.prefix(64))),
            perms: ["rooms:create", "rooms:join", "chat:send", "downloads:create"],
            iat: now,
            exp: now + ttl
        )
        let input = "\(base64URL(json(header))).\(base64URL(json(claims)))"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: SymmetricKey(data: Data(key.secret.utf8)))
        return "\(input).\(base64URL(Data(mac)))"
    }

    private struct Header: Encodable {
        let alg, typ, kid: String
    }

    private struct Claims: Encodable {
        let sub, serverID, aud, name: String
        let perms: [String]
        let iat, exp: Int

        enum CodingKeys: String, CodingKey {
            case sub, serverID = "server_id", aud, name, perms, iat, exp
        }
    }

    /// Sorted keys and unescaped slashes, as `serde_json` writes them.
    private static func json(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings, string arrays and integers always encode.
        return try! encoder.encode(value)
    }
}

/// Base64url without padding (RFC 7515 §2).
func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// The bytes of unpadded, canonical base64url text; `nil` for anything else
/// (padding, or non-zero trailing bits Foundation would tolerate), like `URL_SAFE_NO_PAD`.
func base64URLDecode(_ text: Substring) -> Data? {
    guard text.utf8.allSatisfy({ isASCIIAlphanumeric($0) || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }) else { return nil }
    var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    standard += String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
    guard let data = Data(base64Encoded: standard), base64URL(data) == text else { return nil }
    return data
}
