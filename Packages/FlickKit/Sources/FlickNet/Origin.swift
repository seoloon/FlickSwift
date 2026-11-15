import Foundation

extension URL {
    /// The scheme, host and port, with the scheme's default port when none
    /// is written (`https://h` and `https://h:443` are one origin).
    private var origin: [String?] {
        let scheme = scheme?.lowercased()
        let port = port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : nil)
        return [scheme, host()?.lowercased(), port.map(String.init)]
    }

    /// Whether credentials meant for `other` may be sent to this URL: same
    /// scheme, host and port. Another port or plain HTTP is another origin.
    public func sameOrigin(as other: URL) -> Bool {
        host() != nil && origin == other.origin
    }

    /// This URL without any `user:password@` part: a server address is
    /// stored and shown, and must never carry a secret.
    public var withoutUserInfo: URL {
        guard user(percentEncoded: true) != nil || password(percentEncoded: true) != nil,
              var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        parts.user = nil
        parts.password = nil
        return parts.url ?? self
    }
}
