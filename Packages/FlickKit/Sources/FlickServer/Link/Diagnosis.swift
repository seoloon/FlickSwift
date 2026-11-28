import Foundation
import FlickNet

// "Test the connection": walks the path a real session takes, one step at a
// time, and says which step breaks and what to do about it. Port of
// `DESK/crates/flicksync/src/diagnose.rs`.
//
// Nothing here creates a room. Authentication is probed by reading a room
// that cannot exist: the server authenticates the caller before it looks at
// the id, so a bad key answers 401 and a good one answers 404.

public enum DiagnosisStep: String, CaseIterable, Sendable {
    case config, reach, ready, clock, auth
}

public enum DiagnosisStatus: String, Sendable {
    case ok, failed, skipped
}

public struct DiagnosisCheck: Equatable, Sendable {
    public var step: DiagnosisStep
    public var status: DiagnosisStatus
    /// English, actionable. The UI shows it as is.
    public var detail: String
}

/// Every step is always present (skipped ones included) so the UI list is stable.
public struct DiagnosisReport: Equatable, Sendable {
    public private(set) var checks: [DiagnosisCheck]

    init() {
        checks = DiagnosisStep.allCases.map { DiagnosisCheck(step: $0, status: .skipped, detail: "Not tested.") }
    }

    mutating func set(_ step: DiagnosisStep, _ status: DiagnosisStatus, _ detail: String) {
        guard let i = checks.firstIndex(where: { $0.step == step }) else { return }
        checks[i].status = status
        checks[i].detail = detail
    }

    func status(of step: DiagnosisStep) -> DiagnosisStatus? {
        checks.first { $0.step == step }?.status
    }

    /// Nothing could be tested because the settings are incomplete.
    public static func configFailed(_ detail: String) -> Self {
        var r = Self()
        r.set(.config, .failed, detail)
        return r
    }

    /// A FlickSync answers and is ready to sign people in: enough to keep an
    /// address that was just added. Clock and key problems are reported, not blocking.
    public var reachableAndReady: Bool {
        status(of: .reach) == .ok && status(of: .ready) != .failed
    }

    public var passed: Bool {
        checks.allSatisfy { $0.status != .failed }
    }
}

public enum Diagnosis {
    static let timeout: TimeInterval = 8
    /// FlickSync tolerates 30 s of clock skew by default; warn a little before.
    static let maxSkewSecs = 25
    /// Never a real room id: only there to make the server authenticate us.
    static let probeRoom = "DIAGNOSTIC"

    /// Runs every step against `base`, signing in with `token`.
    public static func run(
        http: HTTPClient,
        base: URL,
        token: @Sendable () async throws(SyncError) -> String,
        now: @Sendable () -> Date = { Date() }
    ) async -> DiagnosisReport {
        var r = DiagnosisReport()
        r.set(.config, .ok, "Address and sign-in are set.")
        let base = httpBase(base)

        // 1. Is there a FlickSync at this address?
        let data: Data
        let response: HTTPURLResponse
        do throws(URLError) {
            (data, response) = try await get(http, base.joining("health"))
        } catch {
            r.set(.reach, .failed, describeTransport(error))
            return r
        }
        let serverTime = response.value(forHTTPHeaderField: "Date").flatMap(parseHTTPDate)
        guard (200..<300).contains(response.statusCode) else {
            let detail = response.statusCode == 404
                ? "The address answers, but it isn't FlickSync (404). Check the port and the path; behind a reverse proxy, make sure it forwards to FlickSync."
                : "The address answers with an error (HTTP \(response.statusCode))."
            r.set(.reach, .failed, detail)
            return r
        }
        guard let health = try? JSONDecoder().decode(Health.self, from: data), health.status == "ok" else {
            r.set(.reach, .failed, "Something answers here, but it isn't FlickSync. Check the address and port.")
            return r
        }
        r.set(.reach, .ok, health.version.map { "FlickSync \($0) found." } ?? "FlickSync found.")

        // 2. Can it sign people in?
        var ready = true
        do throws(URLError) {
            let status = try await get(http, base.joining("ready")).1.statusCode
            switch status {
            case 200..<300: r.set(.ready, .ok, "The server is ready.")
            case 503:
                ready = false
                r.set(.ready, .failed, "The server is running but not ready: it has no signing key configured (FLICKSYNC_AUTH_KEYS), or it is shutting down.")
            case 404: r.set(.ready, .skipped, "This server version doesn't report readiness.")
            default: r.set(.ready, .failed, "The readiness check answered HTTP \(status).")
            }
        } catch {
            r.set(.ready, .failed, describeTransport(error))
        }

        // 3. Are the clocks close enough for tokens to be accepted?
        if let serverTime {
            let skew = clockSkewSecs(local: now(), server: serverTime)
            if abs(skew) > maxSkewSecs {
                let side = skew > 0 ? "ahead of" : "behind"
                r.set(.clock, .failed, "Your clock is \(abs(skew)) s \(side) the server's. Sign-in tokens will be refused; fix the date and time on your computer (or the server).")
            } else {
                r.set(.clock, .ok, "Clocks agree.")
            }
        } else {
            r.set(.clock, .skipped, "The server didn't report its time.")
        }

        // 4. Does the server accept our key?
        guard ready else {
            r.set(.auth, .skipped, "Skipped: the server isn't ready.")
            return r
        }
        let (status, detail) = await probeAuth(http, base, token)
        r.set(.auth, status, detail)
        return r
    }

    private struct Health: Decodable {
        let status: String
        let version: String?
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable {
            let message: String
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
            }
            enum CodingKeys: String, CodingKey { case message }
        }
        let error: Detail
    }

    private static func get(_ http: HTTPClient, _ url: URL, bearer: String? = nil) async throws(URLError) -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        return try await http.exchange(request)
    }

    private static func probeAuth(_ http: HTTPClient, _ base: URL, _ tokens: @Sendable () async throws(SyncError) -> String) async -> (DiagnosisStatus, String) {
        let token: String
        do throws(SyncError) {
            token = try await tokens()
        } catch {
            switch error {
            case .unauthenticated: return (.failed, "The Flick Server refused to issue a sign-in token.")
            case .notConfigured: return (.failed, "The signing key is missing or malformed. Expected kid:server_id:secret.")
            case .network: return (.failed, "The Flick Server's sign-in endpoint isn't reachable.")
            default: return (.failed, "Couldn't get a sign-in token.")
            }
        }
        let data: Data
        let response: HTTPURLResponse
        do throws(URLError) {
            (data, response) = try await get(http, base.joining("api/v1/rooms/\(probeRoom)"), bearer: token)
        } catch {
            return (.failed, describeTransport(error))
        }
        switch response.statusCode {
        case 401:
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.message ?? ""
            return (.failed, explainRejection(message))
        case 403: return (.failed, "The key is accepted but doesn't allow using rooms.")
        case 500..<600: return (.failed, "The server failed while checking the key (HTTP \(response.statusCode)).")
        // 404 / 400: authenticated, then the made-up room was (rightly) not found.
        default: return (.ok, "The server accepts this key.")
        }
    }

    /// What a 401 from FlickSync means for the person holding the key. The server
    /// words these generically on purpose; each maps to one thing to check.
    static func explainRejection(_ message: String) -> String {
        switch message {
        case "malformed token", "unsupported token algorithm", "token has no key id":
            "The signing key is malformed. Copy it again from the server."
        case "unknown signing key":
            "The server doesn't know this key (its key id). If the key was changed, ask the server's administrator for a new invitation link and paste it again."
        case "token server_id does not match its signing key":
            "The server id (the second part of the key) doesn't match this key id. Paste the invitation link again."
        case "invalid or expired token":
            "The server refused the key: the secret is wrong (if it was changed, ask the administrator for a new invitation link), or the clocks are too far apart."
        case "token lifetime exceeds the allowed maximum":
            "The server refused the token lifetime. Update Flick or the server."
        default:
            "The server refused the key."
        }
    }

    /// Adapted: chosen on the `URLError` code, where the desktop matches the error text.
    static func describeTransport(_ error: URLError) -> String {
        switch error.code {
        case .timedOut:
            "No answer within 8 seconds. Check the address and port, and that no firewall blocks it."
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired:
            "The secure connection failed (certificate or HTTPS problem). If the server has no certificate, use http:// instead of https://."
        case .cannotFindHost, .dnsLookupFailed:
            "Unknown host: the address doesn't resolve. Check it for a typo."
        case .cannotConnectToHost:
            "Connection refused: nothing listens on this port. Check the port and that FlickSync is running."
        default:
            "Couldn't connect to the server. Check the address, the port and your network."
        }
    }

    /// Seconds the local clock is ahead of the server's (negative: behind).
    static func clockSkewSecs(local: Date, server: Date) -> Int {
        Int(local.timeIntervalSince1970.rounded(.down)) - Int(server.timeIntervalSince1970.rounded(.down))
    }

    /// Settings may hold a `ws://` address; the probes are plain HTTP.
    static func httpBase(_ base: URL) -> URL {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        switch parts.scheme?.lowercased() {
        case "ws": parts.scheme = "http"
        case "wss": parts.scheme = "https"
        default: return base
        }
        return parts.url ?? base
    }

    /// An IMF-fixdate (`Tue, 15 Nov 1994 08:12:31 GMT`), the form RFC 9110 servers send.
    // shortcut: the obsolete RFC 850 and asctime forms httpdate also reads are not, add them if a server sends one.
    static func parseHTTPDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: text)
    }
}
