import Foundation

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
