import Foundation
import Synchronization
import Testing

/// A clock that only moves when the test says so: lockouts and the
/// discovery deadline are checked without waiting for them.
final class ManualClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private struct Sleeper { var id: Int; var deadline: Instant; var continuation: CheckedContinuation<Void, any Error> }
    private struct State { var now = Instant(offset: .zero); var next = 0; var sleepers: [Sleeper] = [] }
    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    /// Sleeps still waiting for their time.
    var pending: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = state.withLock { s -> Int in s.next += 1; return s.next }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                // Cancelled before it was listed: the cancel handler had nothing to remove.
                if Task.isCancelled { return c.resume(throwing: CancellationError()) }
                let fire = state.withLock { s -> Bool in
                    if deadline <= s.now { return true }
                    s.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: c))
                    return false
                }
                if fire { c.resume() }
            }
        } onCancel: {
            let found = state.withLock { s -> Sleeper? in
                guard let at = s.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return s.sleepers.remove(at: at)
            }
            found?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { s -> [Sleeper] in
            s.now = s.now.advanced(by: duration)
            let due = s.sleepers.filter { $0.deadline <= s.now }
            s.sleepers.removeAll { $0.deadline <= s.now }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }
}

/// Polls `condition` (real time, up to `limit`) while other tasks and the
/// stubbed network make progress. A timeout is a test failure, never a silent pass.
@MainActor func eventually(_ limit: Duration = .seconds(5), sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let end = ContinuousClock.now + limit
    while !condition(), ContinuousClock.now < end {
        try? await Task.sleep(for: .milliseconds(2))
    }
    if !condition() { Issue.record("timed out waiting for a condition", sourceLocation: sourceLocation) }
}
