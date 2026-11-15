import Foundation
import FlickCore

/// One HTTP policy for every provider and for the image cache: timeouts,
/// proxy, connection pooling, user agent, error mapping and log redaction.
/// Port of `DESK/crates/net/src/lib.rs`.
public final class HTTPClient: Sendable {
    public static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "Flick/\(version ?? "1.0")"
    }()

    private let session: URLSession

    /// The configuration the session runs with (a copy, for inspection).
    public var configuration: URLSessionConfiguration { session.configuration }

    /// `streaming`: the timeout is on each wait for data, not on the whole
    /// request, which would cut a long body (a film relayed to a cast receiver).
    public init(settings: NetworkSettings, streaming: Bool = false, configuration: URLSessionConfiguration = .default) throws(FlickError) {
        // swiftlint:disable:next force_cast
        let config = configuration.copy() as! URLSessionConfiguration
        let timeout = TimeInterval(settings.timeoutSecs)
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = streaming ? 60 * 60 * 24 * 7 : timeout
        config.httpMaximumConnectionsPerHost = max(1, settings.concurrentRequests)
        var headers = config.httpAdditionalHeaders ?? [:]
        headers["User-Agent"] = Self.userAgent
        config.httpAdditionalHeaders = headers
        var credential: URLCredential?
        if let proxy = settings.proxy {
            let (dictionary, proxyCredential) = try Self.proxyDictionary(proxy)
            config.connectionProxyDictionary = dictionary
            credential = proxyCredential
        }
        if settings.allowInvalidCertificates || credential != nil {
            let delegate = PolicyDelegate(trustAnyServer: settings.allowInvalidCertificates, proxyCredential: credential)
            session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        } else {
            session = URLSession(configuration: config)
        }
    }

    deinit { session.finishTasksAndInvalidate() }

    /// Sends the request; any failure, transport or HTTP status, becomes a `FlickError`.
    public func data(for request: URLRequest) async throws(FlickError) -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.map(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw .protocol(FlickCode.netBadAnswer.tag("The server's answer could not be understood. Is the server up to date?"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.statusError(http.statusCode)
        }
        return (data, http)
    }

    public func data(from url: URL) async throws(FlickError) -> (Data, HTTPURLResponse) {
        try await data(for: URLRequest(url: url))
    }

    /// Sends the request and decodes the JSON body.
    public func json<T: Decodable>(_ type: T.Type = T.self, for request: URLRequest, decoder: JSONDecoder = JSONDecoder()) async throws(FlickError) -> T {
        let (data, _) = try await self.data(for: request)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw .protocol(FlickCode.netBadAnswer.tag("The server's answer could not be understood. Is the server up to date?"))
        }
    }

    // MARK: Error mapping

    /// Maps a transport error to a domain error (never carries a token).
    public static func map(_ error: any Error) -> FlickError {
        guard let url = error as? URLError else {
            return .network(FlickCode.netOther.tag("The connection to the server failed (\(Redact.tokens(error.localizedDescription)))."))
        }
        switch url.code {
        case .timedOut:
            return .network(FlickCode.netTimeout.tag("The server took too long to answer."))
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired:
            return .network(FlickCode.netTLS.tag("The secure connection to the server could not be trusted (HTTPS certificate)."))
        case .appTransportSecurityRequiresSecureConnection:
            return .network(FlickCode.netInsecure.tag("The system refused an unencrypted (http://) connection to the server. Try its https:// address."))
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .networkConnectionLost:
            return .network(FlickCode.netUnreachable.tag("Flick could not reach the server. Check that it is on and that the address is right."))
        default:
            return .network(FlickCode.netOther.tag("The connection to the server failed (\(Redact.tokens(url.localizedDescription)))."))
        }
    }

    /// Maps an HTTP status that is not a success.
    public static func statusError(_ status: Int) -> FlickError {
        switch status {
        case 401:
            return .unauthorized
        case 403:
            return .forbidden(FlickCode.authForbidden.tag("The server does not allow this for your account."))
        case 404:
            return .notFound(FlickCode.srvNotFound.tag("The server does not have what was asked for. It may have been removed: refresh the library."))
        case 408, 504:
            return .network(FlickCode.netTimeout.tag("The server took too long to answer."))
        case 500...599:
            return .protocol(FlickCode.netServerError.tag("The server had a problem (HTTP \(status)). Try again in a moment."))
        default:
            return .protocol(FlickCode.netBadAnswer.tag("The server refused the request (HTTP \(status))."))
        }
    }

    // MARK: Proxy

    /// The proxy dictionary and the proxy credentials, if the address carries `user:password@`.
    /// An invalid address is reported without echoing any of it: it may hold a password.
    private static func proxyDictionary(_ proxy: String) throws(FlickError) -> ([AnyHashable: Any], URLCredential?) {
        let invalid = FlickError.invalid(FlickCode.netProxy.tag("The proxy address in the settings is not valid."))
        let text = proxy.contains("://") ? proxy : "http://\(proxy)"
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else { throw invalid }
        let scheme = (parts.scheme ?? "http").lowercased()
        var dictionary: [AnyHashable: Any]
        switch scheme {
        case "http", "https":
            let port = parts.port ?? (scheme == "https" ? 443 : 80)
            dictionary = [
                "HTTPEnable": 1, "HTTPProxy": host, "HTTPPort": port,
                "HTTPSEnable": 1, "HTTPSProxy": host, "HTTPSPort": port,
            ]
        case "socks5", "socks5h", "socks":
            dictionary = ["SOCKSEnable": 1, "SOCKSProxy": host, "SOCKSPort": parts.port ?? 1080]
        default:
            throw invalid
        }
        guard let user = parts.user, !user.isEmpty else { return (dictionary, nil) }
        let password = parts.password ?? ""
        dictionary["kCFProxyUsernameKey"] = user
        dictionary["kCFProxyPasswordKey"] = password
        return (dictionary, URLCredential(user: user, password: password, persistence: .forSession))
    }
}

/// The session's challenge policy: the explicit "allow invalid certificates"
/// opt-in (for LAN servers), and the credentials of an authenticated proxy.
private final class PolicyDelegate: NSObject, URLSessionDelegate, Sendable {
    let trustAnyServer: Bool
    let proxyCredential: URLCredential?

    init(trustAnyServer: Bool, proxyCredential: URLCredential?) {
        self.trustAnyServer = trustAnyServer
        self.proxyCredential = proxyCredential
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        if trustAnyServer, space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        if let proxyCredential, space.isProxy(), challenge.previousFailureCount == 0 {
            return (.useCredential, proxyCredential)
        }
        return (.performDefaultHandling, nil)
    }
}
