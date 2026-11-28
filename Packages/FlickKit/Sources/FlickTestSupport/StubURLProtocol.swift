import Foundation
import FlickCore
import FlickNet

/// What a stub answers: status, headers, body. Throw a `URLError` to simulate a transport failure,
/// `StubNoAnswer` for a server that never answers.
/// A 3xx with a `Location` header is a redirect, followed like a real one.
public typealias StubHandler = @Sendable (URLRequest) throws -> (Int, [String: String], Data)

/// Thrown by a handler: the server never answers. The request only ends when
/// its task is cancelled (or the client's timeout fires), without blocking
/// the thread the stubs run on.
public struct StubNoAnswer: Error {
    public init() {}
}

/// One stubbed network, private to the client it makes. Swift Testing runs
/// tests in parallel, so there is no global handler: each client carries an
/// `X-Stub-Session` header and `StubURLProtocol` routes by it.
public final class StubSession: Sendable {
    public let id = UUID().uuidString
    private let state = Lock<[URLRequest]>([])
    let handler: StubHandler

    public init(_ handler: @escaping StubHandler) {
        self.handler = handler
        StubURLProtocol.registry.withLock { $0[id] = self }
    }

    /// The requests received so far, oldest first (without the routing header).
    public var requests: [URLRequest] { state.withLock { $0 } }

    /// The paths (with query) of the requests received, handy in assertions.
    public var paths: [String] {
        requests.map { request in
            guard let url = request.url else { return "" }
            return url.path + (url.query.map { "?\($0)" } ?? "")
        }
    }

    func record(_ request: URLRequest) { state.withLock { $0.append(request) } }

    /// A client whose every request goes to this stub.
    public func client(settings: NetworkSettings = NetworkSettings(), streaming: Bool = false) -> HTTPClient {
        do {
            return try HTTPClient(settings: settings, streaming: streaming, configuration: configuration)
        } catch {
            preconditionFailure("stubbed client: \(error)")
        }
    }

    /// A session configuration whose every request goes to this stub (any task kind).
    public var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [StubURLProtocol.header: id]
        return configuration
    }
}

extension HTTPClient {
    /// A client answered by `handler`, for tests:
    /// `let client = HTTPClient.stubbed { _ in (200, ["Content-Type": "application/json"], data) }`.
    public static func stubbed(_ handler: @escaping StubHandler) -> HTTPClient {
        StubSession(handler).client()
    }

    /// A client plus its session, to assert on the requests it sent.
    public static func recordingStub(_ handler: @escaping StubHandler) -> (client: HTTPClient, session: StubSession) {
        let session = StubSession(handler)
        return (session.client(), session)
    }
}

public final class StubURLProtocol: URLProtocol {
    static let header = "X-Stub-Session"
    static let registry = Lock<[String: StubSession]>([:])

    public override class func canInit(with request: URLRequest) -> Bool { true }
    public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    public override func startLoading() {
        var request = self.request
        guard let id = request.value(forHTTPHeaderField: Self.header),
              let session = Self.registry.withLock({ $0[id] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        request.setValue(nil, forHTTPHeaderField: Self.header)
        if request.httpBody == nil, let stream = request.httpBodyStream {
            request.httpBody = Self.read(stream)
        }
        session.record(request)
        do {
            let (status, headers, body) = try session.handler(request)
            let response = HTTPURLResponse(url: request.url ?? URL(fileURLWithPath: "/"), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            // A redirect is followed the way URLSession does: the next request
            // carries the same headers, and the session delegate may change it.
            if (300..<400).contains(status), let location = headers["Location"],
               let target = URL(string: location, relativeTo: request.url)?.absoluteURL {
                var next = self.request
                next.url = target
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch is StubNoAnswer {
            return
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    public override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

/// A tiny lock-protected box (`NSLock`), Sendable by construction.
final class Lock<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}
