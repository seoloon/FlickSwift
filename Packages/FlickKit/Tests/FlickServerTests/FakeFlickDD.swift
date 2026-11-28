#if !os(tvOS)
import Foundation
import Synchronization
import FlickNet
import FlickTestSupport
@testable import FlickServer

/// What the fake answers to one request instead of the bytes asked for.
enum FakeAnswer: Sendable {
    /// A status with the server's error code (and `Retry-After`, in seconds).
    case status(Int, code: String = "", retryAfter: Int? = nil)
    /// No answer until the request is cancelled.
    case hang
    /// A 200 with the whole file: the validator did not match.
    case whole
    /// A good 206 whose body stops after this many bytes.
    case short(Int)
    /// The bytes asked for, after a real pause (so that downloads overlap).
    case slow(Duration)
}

/// A FlickDD server: grants are created and released through `StubURLProtocol`
/// (`POST` / `DELETE`), segments are served by this transport with `Range`
/// support. `create(n)` can break the n-th create (from 1), `hook(n)` the
/// n-th segment request (from 0), as `hook` does in DESK `tests/download.rs`.
final class FakeFlickDD: SegmentTransport, DownloadSource {
    static let chunk: UInt64 = 1000
    static let base = URL(string: "https://flick.example.com/sync/")!

    static func content(_ size: Int) -> Data {
        Data((0..<size).map { UInt8($0 * 7 % 251) })
    }

    struct State: Sendable {
        var creates = 0
        var deletes = 0
        /// Segment requests received.
        var calls = 0
        var ranges: [String] = []
        var deletedTokens: [String] = []
        /// Grants created and not released, and the most there ever were.
        var alive: Set<String> = []
        var maxAlive = 0
        /// Segment requests in flight, and the most there ever were.
        var running = 0
        var maxRunning = 0
        var inFlight: [String: Int] = [:]
        var cancelled: Set<String> = []
        /// Rules of the guide the client broke.
        var problems: [String] = []
        /// Segments a background session finished while the app was gone, by `<id>:<offset>`.
        var pending: [String: SegmentResult] = [:]
    }

    final class Box: Sendable {
        let state = Mutex(State())
    }

    let data: Data
    let etag: String
    let directory: URL
    private let scratch: URL
    private let http: HTTPClient
    private let hook: @Sendable (Int) -> FakeAnswer?
    private let box: Box

    init(size: Int = 3500, etag: String = "\"e1\"", directory: URL, scratch: URL,
         create: @escaping @Sendable (Int) -> FakeAnswer? = { _ in nil },
         hook: @escaping @Sendable (Int) -> FakeAnswer? = { _ in nil }) {
        let box = Box()
        let quotedTag = etag.replacingOccurrences(of: "\"", with: "\\\"")
        self.data = Self.content(size)
        self.etag = etag
        self.directory = directory
        self.scratch = scratch
        self.hook = hook
        self.box = box
        self.http = HTTPClient.stubbed { request in
            let json = ["Content-Type": "application/json"]
            switch request.httpMethod ?? "" {
            case "POST" where request.url?.path == "/sync/api/v1/downloads":
                let n = box.state.withLock { s -> Int in s.creates += 1; return s.creates }
                if case .status(let status, let code, _)? = create(n) {
                    return (status, json, Data(#"{"error":{"code":"\#(code)","message":"x"}}"#.utf8))
                }
                box.state.withLock { s in
                    s.alive.insert("tok\(n)")
                    s.maxAlive = max(s.maxAlive, s.alive.count)
                }
                let grant = #"{"url":"/api/v1/downloads/D\#(n)/file","download_id":"D\#(n)","token":"tok\#(n)","size":\#(size),"filename":"The Long Night (2021).mkv","mime":"video/x-matroska","etag":"\#(quotedTag)","chunk_bytes":\#(FakeFlickDD.chunk),"max_range_bytes":\#(64 * FakeFlickDD.chunk),"rate_limit_bps":1000000,"expires_at":0}"#
                return (201, json, Data(grant.utf8))
            case "DELETE":
                let token = String(request.value(forHTTPHeaderField: "Authorization")?.dropFirst("Bearer ".count) ?? "")
                box.state.withLock { s in
                    s.deletes += 1
                    s.deletedTokens.append(token)
                    s.alive.remove(token)
                    if request.url?.path != "/sync/api/v1/downloads/D\(token.dropFirst(3))" {
                        s.problems.append("DELETE goes to the grant, with its token")
                    }
                }
                return (204, [:], Data())
            default:
                return (405, [:], Data())
            }
        }
    }

    /// What the server saw so far.
    var snapshot: State { box.state.withLock { $0 } }

    func connect() async throws(DownloadFailure) -> (link: DownloadLink, jwt: String) {
        (DownloadLink(http: http, base: Self.base), "jwt")
    }

    func cancel(download id: String) {
        box.state.withLock { _ = $0.cancelled.insert(id) }
    }

    func pendingResult(download id: String, offset: UInt64) -> SegmentResult? {
        box.state.withLock { $0.pending.removeValue(forKey: "\(id):\(offset)") }
    }

    func forgetPending(except ids: Set<String>) {
        let stale = box.state.withLock { s in
            let keys = s.pending.keys.filter { !ids.contains(String($0.prefix { $0 != ":" })) }
            return keys.compactMap { s.pending.removeValue(forKey: $0) }
        }
        for result in stale { try? FileManager.default.removeItem(at: result.body) }
    }

    /// Leaves bytes `start...end` of the file as a segment the background session finished for `id`.
    func leavePending(id: String, start: Int, end: Int) throws {
        let headers = ["Content-Range": "bytes \(start)-\(end)/\(data.count)", "Content-Length": "\(end - start + 1)"]
        let result = try respond(206, headers, data.subdata(in: start..<end + 1), URLRequest(url: Self.base))
        box.state.withLock { $0.pending["\(id):\(start)"] = result }
    }

    func fetch(_ request: URLRequest, download id: String, offset: UInt64) async throws(DownloadFailure) -> SegmentResult {
        let token = String(request.value(forHTTPHeaderField: "Authorization")?.dropFirst("Bearer ".count) ?? "")
        let range = request.value(forHTTPHeaderField: "Range") ?? ""
        let n = box.state.withLock { s -> Int in
            let n = s.calls
            s.calls += 1
            s.ranges.append(range)
            s.cancelled.remove(id)
            if request.value(forHTTPHeaderField: "If-Range") != etag { s.problems.append("If-Range must carry the grant's ETag") }
            if !token.hasPrefix("tok") || request.url?.query != "token=\(token)" { s.problems.append("the grant token goes in Bearer and ?token=") }
            if !s.alive.contains(token) { s.problems.append("a request on a released grant") }
            s.inFlight[token, default: 0] += 1
            if s.inFlight[token, default: 0] > 1 { s.problems.append("two requests on one grant") }
            s.running += 1
            s.maxRunning = max(s.maxRunning, s.running)
            return n
        }
        defer {
            box.state.withLock { s in
                s.inFlight[token, default: 1] -= 1
                s.running -= 1
            }
        }
        let planned = hook(n)
        switch planned {
        case .hang?:
            while !Task.isCancelled, !box.state.withLock({ $0.cancelled.contains(id) }) {
                try? await Task.sleep(for: .milliseconds(5))
            }
            throw .network("cancelled")
        case .status(let status, let code, let retryAfter)?:
            var headers = ["Content-Type": "application/json"]
            if let retryAfter { headers["Retry-After"] = "\(retryAfter)" }
            return try respond(status, headers, Data(#"{"error":{"code":"\#(code)","message":"x"}}"#.utf8), request)
        case .whole?:
            return try respond(200, ["Content-Length": "\(data.count)"], data, request)
        case .slow(let pause)?:
            try? await Task.sleep(for: pause)
        case .short?, nil:
            break
        }
        // `bytes=a-b`, served as the real server does.
        let bounds = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
        guard bounds.count == 2, bounds[0] < data.count else { return try respond(416, [:], Data(), request) }
        let (start, end) = (bounds[0], min(bounds[1], data.count - 1))
        if UInt64(start) != offset { box.state.withLock { $0.problems.append("the request starts at the local offset") } }
        var body = data.subdata(in: start..<end + 1)
        if case .short(let kept)? = planned { body = body.prefix(kept) }
        let headers = ["Content-Range": "bytes \(start)-\(end)/\(data.count)", "Content-Length": "\(end - start + 1)"]
        return try respond(206, headers, body, request)
    }

    private func respond(_ status: Int, _ headers: [String: String], _ body: Data, _ request: URLRequest) throws(DownloadFailure) -> SegmentResult {
        let file = scratch.appending(component: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            try body.write(to: file)
        } catch {
            throw .disk("fake: \(error)")
        }
        let response = HTTPURLResponse(url: request.url ?? Self.base, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return SegmentResult(response: response, body: file, bytes: UInt64(body.count))
    }
}

/// Values recorded from any task: sleeps asked for, events sent.
final class Recorder<T: Sendable>: Sendable {
    private let items = Mutex<[T]>([])
    func append(_ value: T) { items.withLock { $0.append(value) } }
    var all: [T] { items.withLock { $0 } }
}
#endif
