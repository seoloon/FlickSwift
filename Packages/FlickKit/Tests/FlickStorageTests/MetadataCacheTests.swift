import Foundation
import Testing
@testable import FlickStorage

@Suite struct MetadataCacheTests {
    @Test func putGetTTLAndInvalidation() async throws {
        let c = try MetadataCache(path: nil)
        try await c.put(server: "s1", key: "s1:home", value: [1, 2, 3], ttlSecs: 300)
        try await c.put(server: "s1", key: "s1:item:42", value: "x", ttlSecs: 0)
        try await c.put(server: "s2", key: "s2:home", value: "y", ttlSecs: 300)

        let home: Cached<[Int]> = try #require(try await c.get("s1:home"))
        #expect(home.fresh)
        #expect(home.value == [1, 2, 3])
        #expect(abs(home.storedAt.timeIntervalSinceNow) < 5)
        let item: Cached<String> = try #require(try await c.get("s1:item:42"))
        #expect(!item.fresh, "ttl 0 is immediately stale")

        #expect(try await c.invalidate("s1:item:4") == 0, "an exact key, never a prefix")
        #expect(try await c.invalidate("s1:item:42") == 1)
        #expect(try await c.invalidateServer("s1") == 1)
        let other: Cached<String>? = try await c.get("s2:home")
        #expect(other != nil)
        // A value of another shape is a miss, not an error.
        let wrong: Cached<[Int]>? = try await c.get("s2:home")
        #expect(wrong == nil)

        #expect(try await c.purgeOlderThan(-10) == 1)
        try await c.put(server: "s", key: "k", value: 1, ttlSecs: 5)
        try await c.clear()
        let gone: Cached<Int>? = try await c.get("k")
        #expect(gone == nil)
    }

    @Test func invalidatingAKeyLeavesItsLookalikes() async throws {
        let c = try MetadataCache(path: nil)
        for key in ["srv:item:12", "srv:item:123", "a_b", "axb", "100%", "100x"] {
            try await c.put(server: "s", key: key, value: Data([1, 2]), ttlSecs: 60)
        }
        #expect(try await c.invalidate("srv:item:12") == 1)
        #expect(try await c.invalidate("a_b") == 1)
        #expect(try await c.invalidate("100%") == 1)
        let kept: Cached<Data>? = try await c.get("srv:item:123")
        #expect(kept?.value == Data([1, 2]), "blobs come back whole")
        #expect(try await c.invalidateServer("s") == 3)
    }

    @Test func persistsOnDisk() async throws {
        let url = makeTempDir().appendingPathComponent("cache.sqlite")
        let a = try MetadataCache(path: url)
        try await a.put(server: "s", key: "k", value: "v", ttlSecs: 60)
        let b = try MetadataCache(path: url)
        let got: Cached<String>? = try await b.get("k")
        #expect(got?.value == "v")
    }
}
