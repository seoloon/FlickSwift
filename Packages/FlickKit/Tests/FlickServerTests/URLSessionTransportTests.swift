#if !os(tvOS)
import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

// The system transport (D-C5-3), through `StubURLProtocol`: the app's own
// session is a background one, which takes no custom protocol, so the tests
// check its configuration apart.
@Suite struct URLSessionTransportTests {
    static let id = "0123456789abcdef0123456789abcdef"
    static let base = URL(string: "https://flick.example.com/sync/")!
    static let grantJSON = #"{"url":"/api/v1/downloads/D1/file","download_id":"D1","token":"tok1","size":100,"filename":"x.mkv","etag":"\"e1\"","chunk_bytes":10}"#

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(component: "flickdd-transport-\(UUID().uuidString)")
    }

    /// A transport answered by `handler`, and the request of the segment at `offset`.
    static func setUp(offset: UInt64 = 0, _ handler: @escaping StubHandler) throws -> (URLSessionTransport, StubSession, URLRequest, URL) {
        let (client, stub) = HTTPClient.recordingStub(handler)
        let grant = try JSONDecoder().decode(Grant.self, from: Data(grantJSON.utf8))
        let request = try DownloadAPI.segmentRequest(DownloadLink(http: client, base: base), grant, offset: offset, end: offset + 9)
        let dir = folder()
        return (URLSessionTransport(directory: dir, configuration: stub.configuration), stub, request, dir)
    }

    @Test func theDownloadTokenTravelsInTheQueryAndTheHeader() async throws {
        let body = Data((0..<10).map { UInt8($0) })
        let (transport, stub, request, dir) = try Self.setUp { _ in
            (206, ["Content-Range": "bytes 0-9/100", "Content-Length": "10"], body)
        }
        let result = try await transport.fetch(request, download: Self.id, offset: 0)
        let sent = try #require(stub.requests.first)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer tok1", "the server prefers the header")
        #expect(sent.url?.query == "token=tok1", "a background session keeps the query")
        #expect(sent.value(forHTTPHeaderField: "Range") == "bytes=0-9" && sent.value(forHTTPHeaderField: "If-Range") == "\"e1\"")
        #expect(result.response.statusCode == 206 && result.bytes == 10)
        #expect(result.body.standardizedFileURL == dir.appending(component: ".segments").appending(component: "\(Self.id)-0").standardizedFileURL)
        #expect(try Data(contentsOf: result.body) == body)
    }

    @Test func aServerAnswerComesBackAsIs() async throws {
        let error = Data(#"{"error":{"code":"DOWNLOAD_NOT_FOUND","message":"x"}}"#.utf8)
        let (transport, _, request, _) = try Self.setUp(offset: 10) { _ in (404, ["Content-Type": "application/json"], error) }
        let result = try await transport.fetch(request, download: Self.id, offset: 10)
        #expect(result.response.statusCode == 404)
        #expect(try Data(contentsOf: result.body) == error)
    }

    @Test func theSessionWaitsForTheNetworkAndIsNotDiscretionary() {
        let wifi = URLSessionTransport.configuration(cellular: false)
        #if os(iOS)
        #expect(wifi.identifier == "com.seoloon.flick.downloads")
        #expect(!wifi.isDiscretionary && wifi.sessionSendsLaunchEvents)
        #else
        #expect(wifi.identifier == nil, "macOS: a default session, same engine")
        #endif
        #expect(wifi.waitsForConnectivity)
        #expect(!wifi.allowsExpensiveNetworkAccess && !wifi.allowsConstrainedNetworkAccess, "Wi-Fi only by default")
        let cellular = URLSessionTransport.configuration(cellular: true)
        #expect(cellular.allowsExpensiveNetworkAccess && cellular.allowsConstrainedNetworkAccess)
    }

    @Test func aStallIsTwentySecondsWithoutData() async throws {
        let configuration = URLSessionTransport.configuration(cellular: false)
        #expect(configuration.timeoutIntervalForRequest == 20)
        #expect(configuration.timeoutIntervalForResource == 3600)
        let (stalled, _, request, _) = try Self.setUp { _ in throw URLError(.timedOut) }
        await #expect(throws: DownloadFailure.stalled) { try await stalled.fetch(request, download: Self.id, offset: 0) }
        let (cut, _, again, _) = try Self.setUp { _ in throw URLError(.networkConnectionLost) }
        await #expect(throws: DownloadFailure.network("URLError \(URLError.Code.networkConnectionLost.rawValue)")) {
            try await cut.fetch(again, download: Self.id, offset: 0)
        }
    }

    /// The system cancels background tasks itself (Background App Refresh off, low resources):
    /// the waiter hears a failure and the manager retries, instead of holding a slot forever.
    @Test(.timeLimit(.minutes(1))) func aTaskTheSystemCancelsAnswersItsWaiter() async throws {
        let (transport, _, request, _) = try Self.setUp { _ in throw URLError(.cancelled) }
        await #expect(throws: DownloadFailure.network("URLError \(URLError.Code.cancelled.rawValue)")) {
            try await transport.fetch(request, download: Self.id, offset: 0)
        }
    }

    /// A cancelled `fetch` (a pause) stops waiting instead of holding its continuation forever.
    @Test(.timeLimit(.minutes(1))) func aCancelledFetchStopsWaiting() async throws {
        let (transport, stub, request, _) = try Self.setUp { _ in (206, ["Content-Range": "bytes 0-9/100"], Data(count: 10)) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await transport.fetch(request, download: Self.id, offset: 0)
        }
        await #expect(throws: DownloadFailure.network("cancelled")) { try await task.value }
        #expect(stub.requests.isEmpty, "nothing is sent for a cancelled call")
    }

    @Test func pendingSegmentsOfOtherDownloadsAreForgotten() throws {
        let dir = Self.folder()
        let segments = dir.appending(component: ".segments")
        try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
        let other = String(repeating: "f", count: 32)
        var files: [URL] = []
        for id in [Self.id, other] {
            let body = segments.appending(component: "\(id)-0")
            try Data([1]).write(to: body)
            try Data(#"{"status":206,"headers":{}}"#.utf8).write(to: body.appendingPathExtension("json"))
            files += [body, body.appendingPathExtension("json")]
        }
        let transport = URLSessionTransport(directory: dir, configuration: .ephemeral)
        transport.forgetPending(except: [Self.id])
        #expect(files.map { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } == [true, true, false, false])
        #expect(transport.pendingResult(download: other, offset: 0) == nil)
        #expect(transport.pendingResult(download: Self.id, offset: 0) != nil, "a listed download keeps its segment")
    }

    @Test func anUnsafeIDNeverNamesAFile() async throws {
        let (transport, stub, request, _) = try Self.setUp { _ in (206, [:], Data()) }
        for id in ["../../victim", "0123456789ABCDEF0123456789ABCDEF", "abc"] {
            await #expect(throws: DownloadFailure.disk("unsafe download id")) { try await transport.fetch(request, download: id, offset: 0) }
        }
        #expect(stub.requests.isEmpty)
        #expect(transport.pendingResult(download: "../x", offset: 0) == nil)
    }

    @Test func aSegmentKeptOnDiskIsFoundAfterRelaunch() throws {
        // What the delegate leaves when nobody waits: the body and its answer, without the URL.
        let dir = Self.folder()
        let segments = dir.appending(component: ".segments")
        try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
        let body = segments.appending(component: "\(Self.id)-2000")
        try Data(repeating: 1, count: 10).write(to: body)
        try Data(#"{"status":206,"headers":{"Content-Range":"bytes 2000-2009/5000"}}"#.utf8).write(to: body.appendingPathExtension("json"))
        // A body without its answer is dropped.
        let orphan = segments.appending(component: "\(Self.id)-0")
        try Data([1]).write(to: orphan)
        let transport = URLSessionTransport(directory: dir, configuration: .ephemeral)
        #expect(!FileManager.default.fileExists(atPath: orphan.path(percentEncoded: false)))
        #expect(transport.pendingResult(download: Self.id, offset: 1000) == nil)
        let found = try #require(transport.pendingResult(download: Self.id, offset: 2000))
        #expect(found.response.statusCode == 206 && found.bytes == 10)
        #expect(found.response.value(forHTTPHeaderField: "Content-Range") == "bytes 2000-2009/5000")
        #expect(transport.pendingResult(download: Self.id, offset: 2000) == nil, "handed out once")
    }
}
#endif
