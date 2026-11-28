#if !os(tvOS)
import Foundation

// How one segment travels (D-C5-3): the manager builds the ranged request
// (`DownloadAPI.segmentRequest`), a transport sends it and hands back the
// answer with its body in a file, and the manager writes that body at the
// offset. `URLSessionTransport` (background session) is the app's; the
// tests use a fake.

/// One segment's answer. `body` is a temporary file the manager deletes once read.
public struct SegmentResult: Sendable {
    public let response: HTTPURLResponse
    public let body: URL
    /// The bytes in `body`.
    public let bytes: UInt64

    public init(response: HTTPURLResponse, body: URL, bytes: UInt64) {
        self.response = response
        self.body = body
        self.bytes = bytes
    }
}

public protocol SegmentTransport: Sendable {
    /// Sends `request` (one segment of download `id`, starting at `offset`).
    /// A status the server chose is not an error: it comes back in `response`.
    func fetch(_ request: URLRequest, download id: String, offset: UInt64) async throws(DownloadFailure) -> SegmentResult
    /// Stops the segment of download `id` in flight, if any.
    func cancel(download id: String)
    /// A segment of download `id` at `offset` that finished while nobody was waiting for it
    /// (the background session went on after the app was killed), taken out of the transport.
    func pendingResult(download id: String, offset: UInt64) -> SegmentResult?
    /// Drops the pending segments of every download not in `ids` (removed, or finished, since).
    func forgetPending(except ids: Set<String>)
}

extension SegmentTransport {
    public func pendingResult(download id: String, offset: UInt64) -> SegmentResult? { nil }
    public func forgetPending(except ids: Set<String>) {}
}
#endif
