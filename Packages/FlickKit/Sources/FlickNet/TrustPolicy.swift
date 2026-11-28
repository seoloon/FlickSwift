import Foundation
import Synchronization

/// "Accept self-signed certificates" (`NetworkSettings.allowInvalidCertificates`),
/// the explicit opt-in for servers on a local network with their own
/// certificate. Every connection to a server honours it: `HTTPClient`, the
/// FlickDD downloads, the watch rooms' WebSocket and the system player. The
/// switch can change while the connections live (settings applied at once).
public final class TrustPolicy: Sendable {
    private let any: Mutex<Bool>

    public init(trustAnyServer: Bool = false) {
        any = Mutex(trustAnyServer)
    }

    public var trustAnyServer: Bool {
        get { any.withLock { $0 } }
        set { any.withLock { $0 = newValue } }
    }

    /// The answer to a server trust challenge while the opt-in is on; `nil`
    /// otherwise, and for any other challenge: the system's handling.
    public func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?)? {
        Self.answer(challenge, trustAnyServer: trustAnyServer)
    }

    static func answer(_ challenge: URLAuthenticationChallenge, trustAnyServer: Bool) -> (URLSession.AuthChallengeDisposition, URLCredential?)? {
        let space = challenge.protectionSpace
        guard trustAnyServer, space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust else { return nil }
        return (.useCredential, URLCredential(trust: trust))
    }
}
