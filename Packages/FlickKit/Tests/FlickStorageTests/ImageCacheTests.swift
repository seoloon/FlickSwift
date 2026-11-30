import Foundation
import Testing
import FlickCore
@testable import FlickStorage

@Suite struct ImageCacheTests {
    @Test func tmdbAndAvatarKeysNeverCollide() {
        let url = URL(string: "https://image.tmdb.org/t/p/w342/abc.jpg")!
        let tmdb = tmdbCacheKey(url)
        #expect(tmdb.count == 64)
        #expect(tmdb != avatarCacheKey(url))
        #expect(tmdb == tmdbCacheKey(url), "stable")
    }

    @Test func keysDependOnSizeAndDoNotLeakTags() {
        let img = ImageRef(item: ItemRef(server: ServerID(), key: "1"), kind: .poster, tag: "/secret?X-Plex-Token=abc")
        let a = cacheKey(img, size: .card)
        let b = cacheKey(img, size: .hero)
        #expect(a != b)
        // A digest only: "abc" alone is hex, so it could turn up in one by chance.
        #expect(a.count == 64 && a.allSatisfy(\.isHexDigit) && !a.contains("secret") && !a.contains("Token"))
    }

    @Test func concurrentWritersOfOneKeyNeverMixTheirBytes() async throws {
        let dir = makeTempDir()
        let cache = try ImageCache(directory: dir, maxBytes: Int.max)
        let key = String(repeating: "0", count: 63) + "7"
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<8 {
                group.addTask {
                    try await cache.put(key, data: Data(repeating: UInt8(i), count: 64 * 1024 + i))
                }
            }
            try await group.waitForAll()
        }
        let bytes = try #require(cache.get(key))
        let first = bytes[bytes.startIndex]
        #expect(bytes.allSatisfy { $0 == first }, "one writer's picture, whole")
        #expect(bytes.count == 64 * 1024 + Int(first))
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(String(key.prefix(2))).path)
        #expect(left.count == 1, "no temp file left behind")
    }

    @Test func lruEvictionKeepsBudget() async throws {
        let cache = try ImageCache(directory: makeTempDir(), maxBytes: 2_000)
        func key(_ i: Int) -> String { String(repeating: "0", count: 63) + String(i) }
        for i in 0..<5 {
            try await cache.put(key(i), data: Data(count: 1_000))
            try await Task.sleep(for: .milliseconds(20))
        }
        _ = try await cache.enforceLimit()
        #expect(await cache.sizeBytes() <= 2_000)
        #expect(cache.get(key(4)) != nil, "most recent kept")
        #expect(cache.get(key(0)) == nil, "oldest evicted")
        try await cache.clear()
        #expect(await cache.sizeBytes() == 0)
    }

    @Test func writesKeepTheBudgetWithoutBeingAsked() async throws {
        let cache = try ImageCache(directory: makeTempDir(), maxBytes: 10_000)
        for i in 0..<ImageCache.trimEvery {
            try await cache.put(String(format: "%064d", i), data: Data(count: 1_000))
        }
        #expect(await cache.sizeBytes() <= 10_000)
    }
}
