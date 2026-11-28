import Foundation
import Synchronization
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
        // Always: it also keeps credentials from following a redirect elsewhere.
        let delegate = PolicyDelegate(trustAnyServer: settings.allowInvalidCertificates, proxyCredential: credential)
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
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

    /// Like `data(for:)`, but refuses a body over `limit` bytes: as soon as
    /// the server announces it, else as soon as that much has arrived (the
    /// transfer is cancelled, nothing more is kept in memory).
    public func data(for request: URLRequest, limit: Int) async throws(FlickError) -> (Data, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        let collector = BodyCollector(limit: limit)
        // The session delegate still applies the redirect and challenge policy.
        task.delegate = collector
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { collector.start(task, continuation: $0) }
        } onCancel: {
            task.cancel()
        }
        let data: Data
        let response: URLResponse
        switch outcome {
        case .tooLarge:
            throw .protocol(FlickCode.netBadAnswer.tag("The server's answer is larger than Flick accepts (\(limit >> 20) MiB)."))
        case .failed(let error):
            throw Self.map(error)
        case .done(let body, let answer):
            (data, response) = (body, answer)
        }
        guard let http = response as? HTTPURLResponse else {
            throw .protocol(FlickCode.netBadAnswer.tag("The server's answer could not be understood. Is the server up to date?"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.statusError(http.statusCode)
        }
        return (data, http)
    }

    /// Same session and policy as `data(for:)`, but every status comes back
    /// with its body (FlickSync and FlickDD read `error.code` and
    /// `Retry-After`), and a transport failure stays a `URLError` so a caller
    /// can tell a refusal, DNS, TLS and a timeout apart.
    public func exchange(_ request: URLRequest) async throws(URLError) -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw error
        } catch is CancellationError {
            throw URLError(.cancelled)
        } catch {
            throw URLError(.unknown)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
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

    // MARK: Redirects

    /// Headers that carry a server's credentials (Jellyfin, Plex).
    static let credentialHeaders = ["Authorization", "X-Emby-Authorization", "X-Emby-Token", "X-Plex-Token"]
    /// Query items that carry one (Plex's token, the TMDB key, a FlickDD download token).
    static let credentialQueryItems: Set<String> = ["x-plex-token", "api_key", "token"]

    /// The request a redirect leads to: without its credentials when it
    /// leaves `origin` (another scheme, host or port: plain HTTP included).
    /// Tokens never go to foreign origins.
    static func redirected(_ request: URLRequest, from origin: URL?) -> URLRequest {
        guard let target = request.url, let origin, !target.sameOrigin(as: origin) else { return request }
        var next = request
        for name in credentialHeaders { next.setValue(nil, forHTTPHeaderField: name) }
        if var parts = URLComponents(url: target, resolvingAgainstBaseURL: false), let items = parts.queryItems,
           items.contains(where: { credentialQueryItems.contains($0.name.lowercased()) }) {
            let kept = items.filter { !credentialQueryItems.contains($0.name.lowercased()) }
            parts.queryItems = kept.isEmpty ? nil : kept
            next.url = parts.url ?? target
        }
        return next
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

/// The session's policy: the explicit "allow invalid certificates" opt-in
/// (for LAN servers), the credentials of an authenticated proxy, and no
/// server credential following a redirect to another origin.
final class PolicyDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let trustAnyServer: Bool
    let proxyCredential: URLCredential?

    init(trustAnyServer: Bool, proxyCredential: URLCredential?) {
        self.trustAnyServer = trustAnyServer
        self.proxyCredential = proxyCredential
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        HTTPClient.redirected(request, from: task.originalRequest?.url ?? response.url)
    }

    /// Session-level challenges (server trust).
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        answer(challenge)
    }

    /// Task-level challenges: a proxy asking for its credentials is one, and
    /// URLSession never hands those to the session-level method.
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        answer(challenge)
    }

    private func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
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

/// Gathers one transfer's body for `HTTPClient.data(for:limit:)`, and
/// cancels it once the body goes over `limit` bytes.
final class BodyCollector: NSObject, URLSessionDataDelegate, Sendable {
    enum Outcome: Sendable {
        case done(Data, URLResponse)
        case tooLarge
        case failed(any Error)
    }

    private struct State {
        var body = Data()
        var response: URLResponse?
        var exceeded = false
        var continuation: CheckedContinuation<Outcome, Never>?
    }

    let limit: Int
    private let state = Mutex(State())

    init(limit: Int) { self.limit = limit }

    func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<Outcome, Never>) {
        state.withLock { $0.continuation = continuation }
        task.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let refuse = state.withLock { s -> Bool in
            s.response = response
            if response.expectedContentLength > Int64(limit) { s.exceeded = true }
            return s.exceeded
        }
        completionHandler(refuse ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let over = state.withLock { s -> Bool in
            guard !s.exceeded else { return true }
            if s.body.count + data.count > limit {
                s.exceeded = true
                s.body = Data()
            } else {
                s.body.append(data)
            }
            return s.exceeded
        }
        if over { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, outcome) = state.withLock { s -> (CheckedContinuation<Outcome, Never>?, Outcome) in
            defer { s.continuation = nil }
            if s.exceeded { return (s.continuation, .tooLarge) }
            if let error { return (s.continuation, .failed(error)) }
            guard let response = s.response else { return (s.continuation, .failed(URLError(.badServerResponse))) }
            return (s.continuation, .done(s.body, response))
        }
        continuation?.resume(returning: outcome)
    }
}
