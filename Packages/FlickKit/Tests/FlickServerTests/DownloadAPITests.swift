#if !os(tvOS)
import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

// Port of DESK `crates/flickdd/src/api.rs` tests, plus the segment request,
// the segment answer check and the grant checks of `create`.
@Suite struct DownloadAPITests {
    static let base = URL(string: "https://flick.example.com/sync/")!

    static func grantJSON(url: String = "/api/v1/downloads/d1/file", size: UInt64 = 3500, chunk: UInt64 = 1000) -> String {
        #"{"url":"\#(url)","download_id":"d1","token":"tok1","size":\#(size),"filename":"The Long Night (2021).mkv","etag":"\"e1\"","chunk_bytes":\#(chunk),"max_range_bytes":64000,"rate_limit_bps":1000000,"expires_at":0}"#
    }

    static func grant() throws -> Grant {
        try JSONDecoder().decode(Grant.self, from: Data(grantJSON().utf8))
    }

    static func link(_ handler: @escaping StubHandler = { _ in (200, [:], Data()) }) -> (DownloadLink, StubSession) {
        let (http, session) = HTTPClient.recordingStub(handler)
        return (DownloadLink(http: http, base: base), session)
    }

    @Test func contentRangeIsParsed() throws {
        let r = try #require(DownloadAPI.parseContentRange("bytes 8388608-16777215/4831838208"))
        #expect(r.0 == 8_388_608 && r.1 == 16_777_215 && r.2 == 4_831_838_208)
        #expect(DownloadAPI.parseContentRange("bytes */100") == nil)
        #expect(DownloadAPI.parseContentRange("items 0-1/2") == nil)
        #expect(DownloadAPI.parseContentRange("bytes 5-x/9") == nil)
    }

    @Test func onlyDownloadPathsAreFollowed() throws {
        let (link, _) = Self.link()
        #expect(try link.resolve("/api/v1/downloads/abc/file").absoluteString == "https://flick.example.com/sync/api/v1/downloads/abc/file")
        #expect(throws: DownloadFailure.self) { try link.resolve("/api/v1/rooms/x") }
        #expect(throws: DownloadFailure.self) { try link.resolve("//evil.example/api/v1/downloads/x") }
        #expect(throws: DownloadFailure.self) { try link.resolve("/api/v1/downloads/../x") }
        #expect(throws: DownloadFailure.self) { try link.resolve("/api/v1/downloads/x?token=1") }
    }

    @Test func segmentRequestCarriesRangeIfRangeAndToken() throws {
        let (link, _) = Self.link()
        let grant = try Self.grant()
        let request = try DownloadAPI.segmentRequest(link, grant, offset: 1000, end: 1999)
        #expect(request.url?.absoluteString == "https://flick.example.com/sync/api/v1/downloads/d1/file?token=tok1")
        #expect(request.value(forHTTPHeaderField: "Range") == "bytes=1000-1999")
        #expect(request.value(forHTTPHeaderField: "If-Range") == "\"e1\"")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok1")
        // The grant decodes the guide's answer, and never shows its token.
        #expect(grant.mime == "" && grant.maxRangeBytes == 64000 && grant.chunkBytes == 1000)
        #expect(!String(describing: grant).contains("tok1"))
        #expect(!String(reflecting: grant).contains("tok1"))
        var dumped = ""
        dump(grant, to: &dumped)
        #expect(!dumped.contains("tok1") && dumped.contains("d1"), "nor visible through reflection")
    }

    @Test func aWholeFileAnswerIsSourceChanged() throws {
        let grant = try Self.grant()
        func check(_ status: Int, _ headers: [String: String], body: String = "") -> Result<UInt64, DownloadFailure> {
            let response = HTTPURLResponse(url: Self.base, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            do throws(DownloadFailure) {
                return .success(try DownloadAPI.check(response, body: Data(body.utf8), grant: grant, offset: 1000))
            } catch {
                return .failure(error)
            }
        }
        let changed = DownloadFailure.http(status: 409, code: "SOURCE_CHANGED", retryAfter: nil)
        #expect(check(200, ["Content-Length": "3500"]) == .failure(changed))
        #expect(check(206, ["Content-Range": "bytes 0-999/3500", "Content-Length": "1000"]) == .failure(changed), "not at the offset")
        #expect(check(206, ["Content-Range": "bytes 1000-1999/9999", "Content-Length": "1000"]) == .failure(changed), "another size")
        #expect(check(206, ["Content-Length": "1000"]) == .failure(changed), "no Content-Range")
        #expect(check(206, ["Content-Range": "bytes 1000-1999/3500", "Content-Length": "1000"]) == .success(1000))
        #expect(check(429, ["Retry-After": " 7 "], body: #"{"error":{"code":"RATE_LIMITED","message":"slow"}}"#)
            == .failure(.http(status: 429, code: "RATE_LIMITED", retryAfter: 7)))
        #expect(check(404, [:]) == .failure(.http(status: 404, code: "", retryAfter: nil)))
    }

    @Test func anUnusableGrantIsRefused() async throws {
        func create(_ status: Int, _ body: String) async -> Result<Grant, DownloadFailure> {
            let (link, _) = Self.link { _ in (status, ["Content-Type": "application/json"], Data(body.utf8)) }
            do throws(DownloadFailure) {
                return .success(try await DownloadAPI.create(link, jwt: "jwt", backend: .jellyfin, itemID: "a1", title: "T", kind: .movie))
            } catch {
                return .failure(error)
            }
        }
        func failure(_ status: Int, _ body: String) async -> DownloadFailure? {
            if case .failure(let f) = await create(status, body) { return f }
            return nil
        }
        let unusable = DownloadFailure.network("unusable grant")
        #expect(await failure(201, Self.grantJSON(size: 0)) == unusable)
        #expect(await failure(201, Self.grantJSON(chunk: 0)) == unusable)
        #expect(await failure(201, Self.grantJSON(url: "/api/v1/downloads/d1")) == unusable)
        #expect(await failure(201, "{}") == .network("malformed create response"))
        #expect(await failure(429, #"{"error":{"code":"TOO_MANY_DOWNLOADS","message":"x"}}"#)
            == .http(status: 429, code: "TOO_MANY_DOWNLOADS", retryAfter: nil))

        let down = DownloadLink(http: .stubbed { _ in throw URLError(.cannotConnectToHost) }, base: Self.base)
        do throws(DownloadFailure) {
            _ = try await DownloadAPI.create(down, jwt: "jwt", backend: .plex, itemID: "a1", title: "T", kind: nil)
            Issue.record("expected a failure")
        } catch {
            #expect(error == .network("URLError \(URLError.Code.cannotConnectToHost.rawValue)"))
        }

        let (link, session) = Self.link { _ in (201, ["Content-Type": "application/json"], Data(Self.grantJSON().utf8)) }
        let long = String(repeating: "\u{E9}", count: 250)
        let grant = try await DownloadAPI.create(link, jwt: "jwt", backend: .jellyfin, itemID: "a1", title: long, kind: .episode)
        #expect(grant.size == 3500 && grant.etag == "\"e1\"")
        let request = try #require(session.requests.last)
        #expect(request.httpMethod == "POST" && request.url?.path == "/sync/api/v1/downloads")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer jwt")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect(body?["backend"] as? String == "jellyfin" && body?["item_id"] as? String == "a1" && body?["kind"] as? String == "episode")
        #expect((body?["title"] as? String)?.unicodeScalars.count == 200)
    }

    @Test func releaseFreesTheSlotWithTheDownloadToken() async throws {
        let (link, session) = Self.link { _ in (404, [:], Data()) }
        await DownloadAPI.release(link, try Self.grant())
        let request = try #require(session.requests.last)
        #expect(request.httpMethod == "DELETE" && request.url?.path == "/sync/api/v1/downloads/d1")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok1")
    }

    @Test func anItemIsSavedWithoutWhatIsWorkedOutAtLoad() throws {
        var item = DownloadItem(NewDownload(backend: .plex, itemID: "42", itemRef: "ref", title: "T", kind: .movie), nowMs: 7)
        #expect(item.id.count == 32 && item.id.allSatisfy(\.isHexDigit) && item.tempName == "\(item.id).part")
        item.missing = true
        let data = try JSONEncoder().encode(item)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains(#""itemId":"42""#) && json.contains(#""state":"queued""#) && !json.contains("missing"))
        let withMissing = json.replacingOccurrences(of: #""createdMs":7"#, with: #""createdMs":7,"missing":true"#)
        #expect(try JSONDecoder().decode(DownloadItem.self, from: Data(withMissing.utf8)).missing == false)
    }
}
#endif
