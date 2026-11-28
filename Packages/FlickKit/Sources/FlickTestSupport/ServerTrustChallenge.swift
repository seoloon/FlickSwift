import Foundation
import Security

/// A server trust challenge, as URLSession hands one to a delegate, for a
/// self-signed certificate (`flick-test.local`, no private key here):
/// tests of the "Accept self-signed certificates" opt-in.
public enum ServerTrustChallenge {
    /// The certificate (DER, base64), made once with `openssl req -x509`.
    static let certificate = "MIIBbDCCARKgAwIBAgIUJOBE60lKwRkdfOa0jrWVkxwppnYwCgYIKoZIzj0EAwIwGzEZMBcGA1UEAwwQZmxpY2stdGVzdC5sb2NhbDAgFw0yNjExMjgxMzQzNDhaGA8yMTI2MTEwNDEzNDM0OFowGzEZMBcGA1UEAwwQZmxpY2stdGVzdC5sb2NhbDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABNlnnRgbj9BQDq06A3N8636tE7QNKXa9sTbnbSNA3CGH9zZKtAKQYvC/w70ay1lM5Wo99HzNZUoUjHfKcbDq4jGjMjAwMB0GA1UdDgQWBBRlPVibH5FcqU6UEOqZXuR/TUKSgDAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0gAMEUCIBSt2RcNvaCo8IB99Lee+La/xxOHB0yjVWdQpne35cZqAiEA7wpzhWBaJCFdX7O3SrGC0m+5BPkGCIyVuk6BVprH7aw="

    /// What a challenge's sender was told (`make(recording:)`).
    public final class Recorder: NSObject, URLAuthenticationChallengeSender, @unchecked Sendable {
        public private(set) var used: URLCredential?
        public private(set) var defaulted = false
        public func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) { used = credential }
        public func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        public func cancel(_ challenge: URLAuthenticationChallenge) {}
        public func performDefaultHandling(for challenge: URLAuthenticationChallenge) { defaulted = true }
    }

    public static func make(recording sender: Recorder? = nil) -> URLAuthenticationChallenge {
        let der = Data(base64Encoded: certificate)!
        let cert = SecCertificateCreateWithData(nil, der as CFData)!
        var trust: SecTrust?
        SecTrustCreateWithCertificates(cert, SecPolicyCreateSSL(true, "flick-test.local" as CFString), &trust)
        let space = TrustSpace(host: "flick-test.local", port: 443, protocol: NSURLProtectionSpaceHTTPS,
                               realm: nil, authenticationMethod: NSURLAuthenticationMethodServerTrust)
        space.trust = trust
        return URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                          failureResponse: nil, error: nil, sender: sender ?? Sender())
    }

    /// Only the system fills `serverTrust`: a test space carries its own.
    private final class TrustSpace: URLProtectionSpace, @unchecked Sendable {
        var trust: SecTrust?
        override var serverTrust: SecTrust? { trust }
    }

    private final class Sender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }
}
