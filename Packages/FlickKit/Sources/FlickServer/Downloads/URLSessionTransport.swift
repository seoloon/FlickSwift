#if !os(tvOS)
import Foundation
import OSLog
import Synchronization
import FlickNet

// Segments through URLSession (D-C5-3). On iOS and iPadOS the session is a
// background one: the system goes on downloading while the app is suspended
// or killed, and wakes it (or a later launch) with the finished files. On
// macOS it is a default session, same engine.
//
// * One download task per segment, described `<id>:<offset>`; a finished
//   file is moved to `Downloads/.segments/<id>-<offset>` before the delegate
//   returns (the system deletes it afterwards).
// * Nobody waiting for it (the app was killed): its answer is kept beside it
//   (`.json`) and `pendingResult` hands it to the manager at the next launch.
// * A task an earlier run left going answers the same segment's `fetch`
//   instead of a second request.
// * The delegate runs on a private queue, never the MainActor.

public final class URLSessionTransport: NSObject, SegmentTransport, URLSessionDownloadDelegate, @unchecked Sendable {
    public static let identifier = "com.seoloon.flick.downloads"
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flickdd")
    private static let instance = Mutex<URLSessionTransport?>(nil)
    /// "Accept self-signed certificates", for the segments: the app sets it
    /// at launch and whenever the setting changes (one transport per process).
    public static let trust = TrustPolicy()

    private typealias Waiter = CheckedContinuation<Result<SegmentResult, DownloadFailure>, Never>

    /// A `fetch` call waiting; `token` tells it from a later call for the same segment.
    private struct Waiting {
        let token: UInt64
        let waiter: Waiter
    }

    private struct State {
        /// `fetch` calls waiting for their segment, by `<id>:<offset>`.
        var waiting: [String: Waiting] = [:]
        /// The last `Waiting.token` given.
        var tokens: UInt64 = 0
        /// Segments that finished with nobody waiting.
        var pending: [String: SegmentResult] = [:]
        /// Downloads that got an answer and did not ask for anything since (a background wake waits for them).
        var answered: Set<String> = []
    }

    /// What is kept of a pending segment's answer: no URL, so no token.
    private struct Saved: Codable {
        let status: Int
        let headers: [String: String]
    }

    private let segments: URL
    private let state: Mutex<State>
    private let queue = OperationQueue()
    /// Set once in `init`, after `super.init()` (the session holds its delegate).
    private var session: URLSession!

    /// The app's transport. A background session exists once per identifier and process,
    /// so the first call's values stay for the life of the process.
    // shortcut: a change of `downloads.cellular` reaches the session at the next launch (give the
    // `ConditionMonitor` the same value); invalidate the session and make it again if that must be live.
    public static func shared(directory: URL, cellular: Bool) -> URLSessionTransport {
        instance.withLock { current in
            if let current { return current }
            let made = URLSessionTransport(directory: directory, configuration: configuration(cellular: cellular))
            current = made
            return made
        }
    }

    /// The session for segments: a stall is 20 s without a byte, a segment gets an hour at most,
    /// and costly or constrained networks (cellular, Low Data Mode) only when allowed (D-C5-6).
    public static func configuration(cellular: Bool) -> URLSessionConfiguration {
        #if os(iOS)
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        #else
        let configuration = URLSessionConfiguration.default
        #endif
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 3600
        configuration.allowsExpensiveNetworkAccess = cellular
        configuration.allowsConstrainedNetworkAccess = cellular
        return configuration
    }

    /// `directory` is the downloads folder; segments go to its `.segments` folder.
    init(directory: URL, configuration: URLSessionConfiguration) {
        let segments = directory.appending(component: ".segments", directoryHint: .isDirectory)
        self.segments = segments
        // Before the session exists: it may start delivering at once.
        state = Mutex(State(pending: Self.load(segments)))
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.seoloon.flick.downloads.delegate"
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    // MARK: SegmentTransport

    public func fetch(_ request: URLRequest, download id: String, offset: UInt64) async throws(DownloadFailure) -> SegmentResult {
        guard let key = Self.key(id, offset) else { throw .disk("unsafe download id") }
        let session = self.session!
        let token = state.withLock { s in
            s.tokens += 1
            return s.tokens
        }
        // Each waiter is resumed once, by whoever removes it from `waiting` under the lock.
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: Waiter) in
                let (now, superseded) = take(key, token: token, else: waiter)
                superseded?.resume(returning: .failure(.network("superseded")))
                if let now {
                    waiter.resume(returning: now)
                    return
                }
                session.getAllTasks { [weak self] tasks in
                    // Cancelled meanwhile: nothing to send.
                    guard let self, self.state.withLock({ $0.waiting[key] != nil }) else { return }
                    // Otherwise a task an earlier run left going answers, or a new one.
                    if !tasks.contains(where: { $0.taskDescription == key && $0.state == .running }) {
                        let task = session.downloadTask(with: request)
                        task.taskDescription = key
                        task.resume()
                    }
                    // The next segment's task exists: a background wake may end. Unless it already answered.
                    self.state.withLock { s in
                        if s.waiting[key] != nil { s.answered.remove(id) }
                    }
                }
            }
        } onCancel: {
            // Only this call's waiter: a later call for the same segment keeps waiting. The task, if any,
            // goes on and its answer is kept as pending for the next `fetch`.
            let waiter = state.withLock { s -> Waiter? in
                guard s.waiting[key]?.token == token else { return nil }
                return s.waiting.removeValue(forKey: key)?.waiter
            }
            waiter?.resume(returning: .failure(.network("cancelled")))
        }
        return try result.get()
    }

    public func cancel(download id: String) {
        let prefix = "\(id):"
        let (waiters, stale) = state.withLock { s in
            s.answered.remove(id)
            let waiters = s.waiting.keys.filter { $0.hasPrefix(prefix) }.compactMap { s.waiting.removeValue(forKey: $0)?.waiter }
            let stale = s.pending.keys.filter { $0.hasPrefix(prefix) }.compactMap { s.pending.removeValue(forKey: $0) }
            return (waiters, stale)
        }
        for waiter in waiters { waiter.resume(returning: .failure(.network("cancelled"))) }
        for result in stale { forget(result, body: true) }
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription?.hasPrefix(prefix) == true { task.cancel() }
        }
    }

    public func pendingResult(download id: String, offset: UInt64) -> SegmentResult? {
        guard let key = Self.key(id, offset) else { return nil }
        return state.withLock { s in
            s.pending.removeValue(forKey: key).map { result in
                forget(result, body: false)
                return result
            }
        }
    }

    public func forgetPending(except ids: Set<String>) {
        let stale = state.withLock { s in
            s.pending.keys.filter { !ids.contains(String($0.prefix { $0 != ":" })) }.compactMap { s.pending.removeValue(forKey: $0) }
        }
        for result in stale { forget(result, body: true) }
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = downloadTask.taskDescription, Self.parse(key) != nil else { return }
        guard let response = downloadTask.response as? HTTPURLResponse else {
            deliver(key, .failure(.network("no HTTP answer")))
            return
        }
        let body = file(key)
        let result: Result<SegmentResult, DownloadFailure>
        do {
            try FileManager.default.createDirectory(at: segments, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: body)
            try FileManager.default.moveItem(at: location, to: body)
            result = .success(SegmentResult(response: response, body: body, bytes: DownloadFiles.size(of: body)))
        } catch {
            result = .failure(.disk(error.localizedDescription))
        }
        deliver(key, result)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, let key = task.taskDescription else { return }
        let code = (error as? URLError)?.code ?? .unknown
        // A `.cancelled` too: the system cancels background tasks itself (Background App Refresh off,
        // low resources). After `cancel(download:)` nobody waits any more; at worst a newer waiter
        // of the same segment gets one failure and retries.
        let url = Redact.tokens(task.originalRequest?.url?.absoluteString ?? "-")
        Self.log.notice("a segment request failed (URLError \(code.rawValue, privacy: .public)): \(url, privacy: .private)")
        // `timeoutIntervalForRequest`: 20 s without a byte.
        deliver(key, .failure(code == .timedOut ? .stalled : .network("URLError \(code.rawValue)")))
    }

    /// A server's certificate: checked by the system unless the person
    /// accepts self-signed ones (`trust`), as `HTTPClient` does.
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        Self.trust.answer(challenge) ?? (.performDefaultHandling, nil)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        Self.trust.answer(challenge) ?? (.performDefaultHandling, nil)
    }

    #if os(iOS)
    /// The completion handler of the wake the system gave the app for this session.
    @MainActor private static var eventsDone: (() -> Void)?

    /// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`: the handler is called
    /// once the session has told everything and the manager has asked for what comes next.
    @MainActor public static func handleEvents(_ completion: @escaping () -> Void) {
        eventsDone?()
        eventsDone = completion
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            // The app is suspended again as soon as the handler runs: let the manager write what
            // arrived and send the next segments first, within the time a wake gets.
            let end = ContinuousClock.now + .seconds(25)
            while !self.state.withLock({ $0.answered.isEmpty }), ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(100))
            }
            Self.eventsDone?()
            Self.eventsDone = nil
        }
    }
    #endif

    // MARK: Plumbing

    /// `<id>:<offset>`, only for a download id of 32 lower-case hex digits: it names a file.
    static func key(_ id: String, _ offset: UInt64) -> String? {
        guard id.utf8.count == 32, id.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }) else { return nil }
        return "\(id):\(offset)"
    }

    /// The download id of a key, when it is one `key` makes.
    private static func parse(_ key: String) -> String? {
        let parts = key.split(separator: ":")
        guard parts.count == 2, let offset = UInt64(parts[1]), Self.key(String(parts[0]), offset) == key else { return nil }
        return String(parts[0])
    }

    private func file(_ key: String) -> URL {
        segments.appending(component: key.replacingOccurrences(of: ":", with: "-"))
    }

    private static func answerFile(_ body: URL) -> URL {
        body.appendingPathExtension("json")
    }

    /// A pending segment for `key` (or the failure of a cancelled task), or else `waiter` waits for it, and the
    /// waiter it replaces, to be told so. Older segments of the same download are dropped.
    private func take(_ key: String, token: UInt64, else waiter: Waiter) -> (now: Result<SegmentResult, DownloadFailure>?, superseded: Waiter?) {
        let id = String(key.prefix { $0 != ":" })
        let prefix = "\(id):"
        return state.withLock { s -> (now: Result<SegmentResult, DownloadFailure>?, superseded: Waiter?) in
            for other in Array(s.pending.keys) where other != key && other.hasPrefix(prefix) {
                if let stale = s.pending.removeValue(forKey: other) { forget(stale, body: true) }
            }
            if let ready = s.pending.removeValue(forKey: key) {
                forget(ready, body: false)
                // An answer again: the manager asks for the next segment after it.
                s.answered.insert(id)
                return (.success(ready), nil)
            }
            // Checked under the lock: a cancellation handler that ran before found nothing to remove.
            if Task.isCancelled { return (.failure(.network("cancelled")), nil) }
            let superseded = s.waiting.updateValue(Waiting(token: token, waiter: waiter), forKey: key)?.waiter
            return (nil, superseded)
        }
    }

    private func deliver(_ key: String, _ result: Result<SegmentResult, DownloadFailure>) {
        let waiter = state.withLock { s -> Waiter? in
            if let waiter = s.waiting.removeValue(forKey: key)?.waiter {
                if let id = Self.parse(key) { s.answered.insert(id) }
                return waiter
            }
            // Under the lock, so a `fetch` finds it at once.
            if case .success(let r) = result {
                s.pending[key] = r
                keep(r)
            }
            return nil
        }
        waiter?.resume(returning: result)
    }

    /// Writes a pending segment's answer beside its body, for a later launch.
    private func keep(_ result: SegmentResult) {
        var headers: [String: String] = [:]
        for (name, value) in result.response.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name] = value }
        }
        let saved = Saved(status: result.response.statusCode, headers: headers)
        try? JSONEncoder().encode(saved).write(to: Self.answerFile(result.body), options: .atomic)
    }

    /// Drops a segment's saved answer, and its body too when asked.
    private func forget(_ result: SegmentResult, body: Bool) {
        try? FileManager.default.removeItem(at: Self.answerFile(result.body))
        if body { try? FileManager.default.removeItem(at: result.body) }
    }

    /// The segments an earlier run kept. A body without its answer cannot be checked: deleted.
    private static func load(_ segments: URL) -> [String: SegmentResult] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: segments.path(percentEncoded: false))) ?? []
        var found: [String: SegmentResult] = [:]
        for name in names where name.hasSuffix(".json") {
            let body = segments.appending(component: String(name.dropLast(".json".count)))
            let parts = body.lastPathComponent.split(separator: "-")
            if parts.count == 2, let offset = UInt64(parts[1]), let key = Self.key(String(parts[0]), offset),
               FileManager.default.fileExists(atPath: body.path(percentEncoded: false)),
               let data = try? Data(contentsOf: segments.appending(component: name)),
               let saved = try? JSONDecoder().decode(Saved.self, from: data),
               let response = HTTPURLResponse(url: body, statusCode: saved.status, httpVersion: "HTTP/1.1", headerFields: saved.headers) {
                found[key] = SegmentResult(response: response, body: body, bytes: DownloadFiles.size(of: body))
            } else {
                try? FileManager.default.removeItem(at: segments.appending(component: name))
            }
        }
        let kept = Set(found.values.map { $0.body.lastPathComponent })
        for name in names where !name.hasSuffix(".json") && !kept.contains(name) {
            try? FileManager.default.removeItem(at: segments.appending(component: name))
        }
        return found
    }
}
#endif
