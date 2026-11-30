import Foundation
import FlickCore

/// Answers kept for a short while, one fetch per key at a time: concurrent
/// callers share it (as `PlexWatchlist` does). Failures are not kept.
actor ShortCache<Key: Hashable & Sendable, Value: Sendable> {
    private let ttl: Duration
    private var stored: [Key: (at: ContinuousClock.Instant, value: Value)] = [:]
    private var fetching: [Key: Task<Result<Value, FlickError>, Never>] = [:]

    /// A minute keeps a screen of genre tiles to one lookup without hiding a server's changes for long.
    init(ttl: Duration = .seconds(60)) { self.ttl = ttl }

    func value(_ key: Key, _ load: @escaping @Sendable () async throws(FlickError) -> Value) async throws(FlickError) -> Value {
        if let hit = stored[key], hit.at.duration(to: .now) < ttl { return hit.value }
        if let running = fetching[key] { return try await running.value.get() }
        let task = Task { () async -> Result<Value, FlickError> in
            do throws(FlickError) { return .success(try await load()) } catch { return .failure(error) }
        }
        fetching[key] = task
        let result = await task.value
        fetching[key] = nil
        if case .success(let value) = result { stored[key] = (.now, value) }
        return try result.get()
    }
}

/// Runs `body` on every input, at most `limit` at a time, and returns the
/// results in the order of the inputs (the desktop's `join_all` / `buffered`).
func orderedConcurrentMap<Input: Sendable, Output: Sendable>(
    _ inputs: [Input],
    limit: Int,
    _ body: @escaping @Sendable (Input) async -> Output
) async -> [Output] {
    guard !inputs.isEmpty else { return [] }
    return await withTaskGroup(of: (Int, Output).self) { group in
        var results = [Output?](repeating: nil, count: inputs.count)
        var next = 0
        while next < min(max(limit, 1), inputs.count) {
            let index = next
            group.addTask { (index, await body(inputs[index])) }
            next += 1
        }
        for await (index, output) in group {
            results[index] = output
            if next < inputs.count {
                let following = next
                group.addTask { (following, await body(inputs[following])) }
                next += 1
            }
        }
        return results.compactMap { $0 }
    }
}
