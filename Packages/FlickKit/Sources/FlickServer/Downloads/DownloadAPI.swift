#if !os(tvOS)
import Foundation
import FlickNet

// The FlickDD REST calls and the ways they fail. Port of
// `DESK/crates/flickdd/src/api.rs`. A segment is one `URLRequest` handed to
// a transport (D-C5-3): this file builds it and checks its answer.

/// Everything that can stop a step. The manager classifies these (section 5 of the guide).
public enum DownloadFailure: Error, Equatable, Sendable, CustomStringConvertible {
    case http(status: Int, code: String, retryAfter: Int?)
    case network(String)
    /// No byte for 20 s.
    case stalled
    /// The body ended early.
    case cutShort
    /// Downloads are not set up (no invitation link).
    case notConfigured(String)
    /// The partial file cannot be written.
    case disk(String)

    static let sourceChanged = Self.http(status: 409, code: "SOURCE_CHANGED", retryAfter: nil)

    public var status: Int {
        if case .http(let status, _, _) = self { return status }
        return 0
    }

    public var code: String {
        if case .http(_, let code, _) = self { return code }
        return ""
    }

    public var description: String {
        switch self {
        case let .http(status, code, _): "HTTP \(status) \(code)"
        case .network(let m): "network: \(m)"
        case .stalled: "no data for 20 s"
        case .cutShort: "the body ended early"
        case .notConfigured(let m), .disk(let m): m
        }
    }
}

/// A grant: the server-side record that lets one file be fetched. The token
/// is a secret: it is never printed nor persisted.
public struct Grant: Decodable, Sendable, CustomStringConvertible, CustomReflectable {
    /// Relative to the server address (`/api/v1/downloads/{id}/file`).
    public let url: String
    public let downloadID: String
    let token: String
    public let size: UInt64
    public let filename: String
    public let mime: String
    public let etag: String
    public let chunkBytes: UInt64
    /// The most the server returns for one ranged request (background segments, D-C5-3).
    public let maxRangeBytes: UInt64?

    enum CodingKeys: String, CodingKey {
        case url, downloadID = "download_id", token, size, filename, mime, etag
        case chunkBytes = "chunk_bytes", maxRangeBytes = "max_range_bytes"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        downloadID = try c.decode(String.self, forKey: .downloadID)
        token = try c.decode(String.self, forKey: .token)
        size = try c.decode(UInt64.self, forKey: .size)
        filename = try c.decode(String.self, forKey: .filename)
        mime = try c.decodeIfPresent(String.self, forKey: .mime) ?? ""
        etag = try c.decode(String.self, forKey: .etag)
        chunkBytes = try c.decode(UInt64.self, forKey: .chunkBytes)
        maxRangeBytes = try c.decodeIfPresent(UInt64.self, forKey: .maxRangeBytes)
    }

    public var description: String { "Grant(size: \(size), filename: \(filename), …)" }

    /// `dump` and `Mirror` never see the token.
    public var customMirror: Mirror {
        Mirror(self, children: ["url": url, "downloadID": downloadID, "token": "…", "size": size, "filename": filename,
                                "mime": mime, "etag": etag, "chunkBytes": chunkBytes, "maxRangeBytes": maxRangeBytes as Any])
    }
}

/// Where a grant lives: enough to talk to its server.
public struct DownloadLink: Sendable {
    public let http: HTTPClient
    public let base: URL

    public init(http: HTTPClient, base: URL) {
        self.http = http
        self.base = base
    }

    /// `path` comes from the server: only plain paths under the downloads API are followed.
    public func resolve(_ path: String) throws(DownloadFailure) -> URL {
        guard path.hasPrefix("/api/v1/downloads/"),
              !path.contains("//"), !path.contains(".."), !path.contains("?"), !path.contains("#") else {
            throw .network("unexpected download path")
        }
        return base.joining(path)
    }
}

public enum DownloadAPI {
    /// `POST /api/v1/downloads`.
    public static func create(_ link: DownloadLink, jwt: String, backend: DownloadBackend, itemID: String, title: String,
                              kind: DownloadKind?) async throws(DownloadFailure) -> Grant {
        struct Body: Encodable {
            let backend: DownloadBackend
            let itemID: String
            let title: String
            let kind: DownloadKind?
            enum CodingKeys: String, CodingKey { case backend, itemID = "item_id", title, kind }
        }
        var request = URLRequest(url: link.base.joining("api/v1/downloads"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 200 characters as Rust counts them (Unicode scalars).
        let short = String(String.UnicodeScalarView(title.unicodeScalars.prefix(200)))
        request.httpBody = try? JSONEncoder().encode(Body(backend: backend, itemID: itemID, title: short, kind: kind))
        let (data, response) = try await send(link, request)
        guard (200..<300).contains(response.statusCode) else { throw failure(response, body: data) }
        let grant: Grant
        do {
            grant = try JSONDecoder().decode(Grant.self, from: data)
        } catch {
            throw .network("malformed create response")
        }
        guard grant.size > 0, grant.chunkBytes > 0, grant.url.hasSuffix("/file") else { throw .network("unusable grant") }
        return grant
    }

    /// `DELETE /api/v1/downloads/{id}`: frees the slot. Best effort, idempotent:
    /// a grant that is already gone is a success.
    public static func release(_ link: DownloadLink, _ grant: Grant) async {
        let path = grant.url.hasSuffix("/file") ? String(grant.url.dropLast("/file".count)) : grant.url
        guard let url = try? link.resolve(path) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue("Bearer \(grant.token)", forHTTPHeaderField: "Authorization")
        _ = try? await link.http.exchange(request)
    }

    /// `bytes=offset-end` with the grant's ETag as validator. The token goes
    /// in the header (which the server prefers) and in `?token=`, which a
    /// background session keeps even when it drops headers (guide §7).
    public static func segmentRequest(_ link: DownloadLink, _ grant: Grant, offset: UInt64, end: UInt64) throws(DownloadFailure) -> URLRequest {
        let url = try link.resolve(grant.url)
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "token", value: grant.token)]
        var request = URLRequest(url: parts?.url ?? url)
        request.setValue("Bearer \(grant.token)", forHTTPHeaderField: "Authorization")
        request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
        request.setValue(grant.etag, forHTTPHeaderField: "If-Range")
        return request
    }

    /// `(start, end, size)` of a `Content-Range: bytes S-E/size` value.
    public static func parseContentRange(_ value: String) -> (UInt64, UInt64, UInt64)? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard v.hasPrefix("bytes ") else { return nil }
        let rest = v.dropFirst("bytes ".count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let range = rest[..<slash]
        guard let dash = range.firstIndex(of: "-"),
              let start = UInt64(range[..<dash]), let end = UInt64(range[range.index(after: dash)...]),
              let size = UInt64(rest[rest.index(after: slash)...]) else { return nil }
        return (start, end, size)
    }

    /// Checks a segment's answer and returns its `Content-Length` (0 when
    /// absent). A `200` (the validator did not match: the whole file) or a
    /// `Content-Range` that does not start at `offset` or has another size is
    /// `SOURCE_CHANGED`; any other status is the server's failure.
    public static func check(_ response: HTTPURLResponse, body: Data?, grant: Grant, offset: UInt64) throws(DownloadFailure) -> UInt64 {
        switch response.statusCode {
        case 206: break
        case 200: throw .sourceChanged
        default: throw failure(response, body: body ?? Data())
        }
        guard case let (start, _, size)? = response.value(forHTTPHeaderField: "Content-Range").flatMap(parseContentRange),
              start == offset, size == grant.size else {
            throw .sourceChanged
        }
        return response.value(forHTTPHeaderField: "Content-Length").flatMap { UInt64($0.trimmingCharacters(in: .whitespaces)) } ?? 0
    }

    // MARK: Private

    private static func send(_ link: DownloadLink, _ request: URLRequest) async throws(DownloadFailure) -> (Data, HTTPURLResponse) {
        do throws(URLError) {
            return try await link.http.exchange(request)
        } catch {
            // Only the kind: the description could carry the download id.
            throw .network("URLError \(error.code.rawValue)")
        }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    /// Port of `failure_from`: the status, the server's `error.code` and `Retry-After` (seconds).
    static func failure(_ response: HTTPURLResponse, body: Data) -> DownloadFailure {
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After")
            .flatMap { UInt64($0.trimmingCharacters(in: .whitespaces)) }.flatMap { Int(exactly: $0) }
        let code = (try? JSONDecoder().decode(ErrorBody.self, from: body).error.code) ?? ""
        return .http(status: response.statusCode, code: code, retryAfter: retryAfter)
    }
}
#endif
