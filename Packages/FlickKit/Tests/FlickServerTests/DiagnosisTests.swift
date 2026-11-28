import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

// Port of DESK `crates/flicksync/src/diagnose.rs` tests (4) and
// `crates/flicksync/tests/diagnose.rs` (7). The canned server is a
// `StubURLProtocol` routed by path: each misconfiguration must end on the
// step (and the advice) that names it.
@Suite struct DiagnosisTests {
    private typealias Reply = (Int, [String: String], String)

    private func run(base: String = "http://127.0.0.1:8787/", _ routes: @escaping @Sendable (String) -> Reply) async -> (DiagnosisReport, StubSession) {
        let (http, session) = HTTPClient.recordingStub { request in
            let (status, headers, body) = routes(request.url?.path ?? "/")
            return (status, headers.merging(["Content-Type": "application/json"]) { a, _ in a }, Data(body.utf8))
        }
        let report = await Diagnosis.run(http: http, base: URL(string: base)!, token: { "test-token" })
        return (report, session)
    }

    private func status(_ r: DiagnosisReport, _ step: DiagnosisStep) -> DiagnosisStatus? {
        r.checks.first { $0.step == step }?.status
    }

    private func detail(_ r: DiagnosisReport, _ step: DiagnosisStep) -> String {
        r.checks.first { $0.step == step }?.detail ?? ""
    }

    // MARK: diagnose.rs

    @Test func rejectionsPointAtThePartOfTheKeyToCheck() {
        #expect(Diagnosis.explainRejection("unknown signing key").contains("new invitation link"))
        #expect(Diagnosis.explainRejection("token server_id does not match its signing key").contains("server id"))
        #expect(Diagnosis.explainRejection("invalid or expired token").contains("secret"))
        #expect(Diagnosis.explainRejection("something new").contains("refused"))
    }

    @Test func skewIsSignedFromOurPointOfView() {
        let t = { (s: Double) in Date(timeIntervalSince1970: s) }
        #expect(Diagnosis.clockSkewSecs(local: t(1_000), server: t(940)) == 60)
        #expect(Diagnosis.clockSkewSecs(local: t(940), server: t(1_000)) == -60)
        #expect(Diagnosis.clockSkewSecs(local: t(1_000), server: t(1_000)) == 0)
    }

    @Test func websocketAddressesAreProbedOverHTTP() {
        #expect(Diagnosis.httpBase(URL(string: "ws://h:8787/")!).scheme == "http")
        #expect(Diagnosis.httpBase(URL(string: "wss://h/")!).scheme == "https")
        #expect(Diagnosis.httpBase(URL(string: "https://h/")!).scheme == "https")
    }

    @Test func anIncompleteSetupReportsEveryStep() {
        let r = DiagnosisReport.configFailed("no address")
        #expect(r.checks.count == DiagnosisStep.allCases.count)
        #expect(!r.passed)
        #expect(r.checks[1].status == .skipped)
        #expect(r.checks[1].detail == "Not tested.")
    }

    // MARK: tests/diagnose.rs

    @Test func aHealthyServerPassesEveryStep() async {
        let (r, session) = await run { path in
            switch path {
            case "/health": (200, [:], #"{"status":"ok","version":"1.2.3"}"#)
            case "/ready": (200, [:], #"{"status":"ready"}"#)
            default: (404, [:], #"{"error":{"code":"ROOM_NOT_FOUND","message":"no such room"}}"#)
            }
        }
        #expect(r.passed, "\(r)")
        #expect(detail(r, .reach).contains("1.2.3"))
        #expect(status(r, .auth) == .ok)
        // No Date header from the canned server: the clock step is skipped, not failed.
        #expect(status(r, .clock) == .skipped)
        #expect(session.paths == ["/health", "/ready", "/api/v1/rooms/DIAGNOSTIC"])
        #expect(session.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    @Test func aServerBehindAProxyPrefixIsReachedUnderThatPrefix() async {
        // Only paths under /sync answer: asking `/health` at the root would 404.
        let (r, _) = await run(base: "http://127.0.0.1:8787/sync/") { path in
            switch path {
            case "/sync/health": (200, [:], #"{"status":"ok"}"#)
            case "/sync/ready": (200, [:], #"{"status":"ready"}"#)
            case "/sync/api/v1/rooms/DIAGNOSTIC": (404, [:], #"{"error":{"code":"ROOM_NOT_FOUND","message":"x"}}"#)
            default: (404, [:], "{}")
            }
        }
        #expect(r.passed, "\(r)")
        #expect(status(r, .auth) == .ok)
    }

    @Test func aRejectedKeySaysWhichPartToCheck() async {
        let (r, _) = await run { path in
            switch path {
            case "/health": (200, [:], #"{"status":"ok"}"#)
            case "/ready": (200, [:], #"{"status":"ready"}"#)
            default: (401, [:], #"{"error":{"code":"UNAUTHENTICATED","message":"unknown signing key"}}"#)
            }
        }
        #expect(status(r, .reach) == .ok)
        #expect(status(r, .auth) == .failed)
        #expect(detail(r, .auth).contains("new invitation link"))
        #expect(r.reachableAndReady, "a refused key does not stop the address from being kept")
    }

    @Test func aServerWithoutKeysIsReportedBeforeAuthIsBlamed() async {
        let (r, _) = await run { path in
            switch path {
            case "/health": (200, [:], #"{"status":"ok"}"#)
            case "/ready": (503, [:], #"{"status":"not_ready"}"#)
            default: (401, [:], #"{"error":{"code":"UNAUTHENTICATED","message":"unknown signing key"}}"#)
            }
        }
        #expect(status(r, .ready) == .failed)
        #expect(status(r, .auth) == .skipped)
        #expect(!r.reachableAndReady)
    }

    @Test func somethingThatIsNotFlickSyncIsNotMistakenForIt() async {
        let (r, _) = await run { _ in (200, [:], "<html>hello</html>") }
        #expect(status(r, .reach) == .failed)
        #expect(detail(r, .reach).contains("isn't FlickSync"))
        #expect(status(r, .auth) == .skipped)
    }

    @Test func aSkewedClockIsNamed() async {
        // Far in the past: any machine's clock is "ahead" of it.
        let (r, _) = await run { path in
            switch path {
            case "/health": (200, ["Date": "Tue, 15 Nov 1994 08:12:31 GMT"], #"{"status":"ok"}"#)
            case "/ready": (200, [:], #"{"status":"ready"}"#)
            default: (404, [:], #"{"error":{"code":"ROOM_NOT_FOUND","message":"x"}}"#)
            }
        }
        #expect(status(r, .clock) == .failed)
        #expect(detail(r, .clock).contains("ahead of"))
    }

    @Test func nothingListeningIsAReachFailure() async {
        let http = HTTPClient.stubbed { _ in throw URLError(.cannotConnectToHost) }
        let r = await Diagnosis.run(http: http, base: URL(string: "http://127.0.0.1:9/")!, token: { "test-token" })
        #expect(status(r, .reach) == .failed)
        #expect(detail(r, .reach).contains("nothing listens on this port"))
        #expect(status(r, .ready) == .skipped)
        #expect(!r.reachableAndReady)
    }
}
