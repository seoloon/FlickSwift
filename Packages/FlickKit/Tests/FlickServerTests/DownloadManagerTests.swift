#if !os(tvOS)
import Foundation
import Testing
import FlickCore
import FlickStorage
@testable import FlickServer

// Port of DESK `crates/flickdd/tests/download.rs` (7 of 9: the two relay
// tests are dropped with `seal` and `relay`, D-C5-5), plus the rules of the
// guide's sections 3.5, 5 and 6. The injected sleep returns at once and
// records what was asked; `unit` is pinned at 0.5, so `backoff(n)` is
// `min(60 s, 1 s · 2ⁿ) / 2`.
@Suite struct DownloadManagerTests {
    static let request = NewDownload(backend: .jellyfin, itemID: "a1b2c3d4", itemRef: "srv:a1b2c3d4", title: "The Long Night", kind: .movie)
    static let content = FakeFlickDD.content(3500)

    struct Harness {
        let root: URL
        let dir: URL
        let store: Store
        let fake: FakeFlickDD
        let manager: DownloadManager
        let sleeps: Recorder<Duration>
        let events: Recorder<DownloadEvent>

        func part(_ item: DownloadItem) -> URL { dir.appending(component: item.tempName) }
        var saved: String { (try? String(contentsOf: root.appending(component: "downloads.json"), encoding: .utf8)) ?? "" }
    }

    static func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(component: "flickdd-\(UUID().uuidString)")
    }

    static func harness(size: Int = 3500, root: URL? = nil, preload: [DownloadItem] = [],
                        sleep: (@Sendable (Duration) async throws -> Void)? = nil,
                        create: @escaping @Sendable (Int) -> FakeAnswer? = { _ in nil },
                        hook: @escaping @Sendable (Int) -> FakeAnswer? = { _ in nil }) throws -> Harness {
        let root = root ?? temporaryRoot()
        let dir = root.appending(component: "downloads")
        let store = try Store(paths: Paths(root: root))
        if !preload.isEmpty { try store.saveDocument(preload, as: "downloads.json") }
        let fake = FakeFlickDD(size: size, directory: dir, scratch: root.appending(component: "segments"), create: create, hook: hook)
        let sleeps = Recorder<Duration>()
        let events = Recorder<DownloadEvent>()
        let manager = DownloadManager(source: fake, transport: fake, store: store,
                                      sleep: sleep ?? { sleeps.append($0) }, unit: { 0.5 }, onEvent: { events.append($0) })
        return Harness(root: root, dir: dir, store: store, fake: fake, manager: manager, sleeps: sleeps, events: events)
    }

    /// A record left by an earlier run, with its partial file to write.
    static func record(state: DownloadState = .queued, offset: UInt64, size: UInt64 = 3500) -> DownloadItem {
        var item = DownloadItem(request, nowMs: 0)
        item.state = state
        item.offset = offset
        item.size = size
        item.etag = "\"e1\""
        return item
    }

    struct TimedOut: Error {}

    static func until(_ h: Harness, _ id: String, _ want: DownloadState, sourceLocation: SourceLocation = #_sourceLocation) async throws -> DownloadItem {
        let end = ContinuousClock.now + .seconds(10)
        while true {
            let current = await h.manager.item(id)
            let item = try #require(current, "the item exists", sourceLocation: sourceLocation)
            if item.state == want { return item }
            if ContinuousClock.now >= end {
                Issue.record("timed out in \(item.state) (offset \(item.offset), note \(item.note ?? "-"), error \(item.error ?? "-"))", sourceLocation: sourceLocation)
                throw TimedOut()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func soon(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !(await condition()) {
            if ContinuousClock.now >= end {
                Issue.record("timed out waiting for a condition", sourceLocation: sourceLocation)
                throw TimedOut()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func changed(_ event: DownloadEvent) -> DownloadItem? {
        guard case .changed(let item) = event else { return nil }
        return item
    }

    // MARK: download.rs

    @Test func aDownloadCompletesAndFreesItsSlot() async throws {
        let h = try Self.harness()
        let it = await h.manager.enqueue(Self.request)
        let done = try await Self.until(h, it.id, .done)
        let file = h.dir.appending(component: "The Long Night (2021).mkv")
        #expect(done.finalName == "The Long Night (2021).mkv")
        #expect(try Data(contentsOf: file) == Self.content)
        #expect(await h.manager.fileURL(it.id) == file)
        #expect(!FileManager.default.fileExists(atPath: h.part(it).path), "the partial file was renamed")
        try await Self.soon { h.fake.snapshot.deletes == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(h.fake.snapshot.deletes == 1, "the grant is cancelled at the end")
        #expect(h.fake.snapshot.creates == 1)
        #expect(h.fake.snapshot.problems == [])
        #expect(h.events.all.contains { Self.changed($0)?.state == .done })
        // The record survives a restart, without the token.
        #expect(h.saved.contains("\"done\"") && !h.saved.contains("tok1"), "the token is never written")
        let again = DownloadManager(source: h.fake, transport: h.fake, store: h.store, onEvent: { _ in })
        #expect(await again.list().map(\.state) == [.done])
    }

    @Test func aServerErrorIsRetriedFromTheLocalOffset() async throws {
        // The second request fails with a 502, then everything works.
        let h = try Self.harness(hook: { $0 == 1 ? .status(502, code: "BACKEND_UNAVAILABLE") : nil })
        let it = await h.manager.enqueue(Self.request)
        _ = try await Self.until(h, it.id, .done)
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == Self.content)
        #expect(h.fake.snapshot.creates == 1, "a 502 does not recreate the grant")
        #expect(h.fake.snapshot.ranges == ["bytes=0-999", "bytes=1000-1999", "bytes=1000-1999", "bytes=2000-2999", "bytes=3000-3499"])
        #expect(h.sleeps.all == [.seconds(1)])
    }

    @Test func aDeadGrantIsRecreatedAndTheDownloadResumes() async throws {
        // The third request finds the grant gone.
        let h = try Self.harness(hook: { $0 == 2 ? .status(404, code: "DOWNLOAD_NOT_FOUND") : nil })
        let it = await h.manager.enqueue(Self.request)
        _ = try await Self.until(h, it.id, .done)
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == Self.content)
        #expect(h.fake.snapshot.creates == 2, "one new grant, same ETag, resumed in place")
        #expect(h.fake.snapshot.ranges[3] == "bytes=2000-2999")
        #expect(h.fake.snapshot.problems == [])
    }

    @Test func aForbiddenAccountFailsWithoutRetrying() async throws {
        let h = try Self.harness(create: { _ in .status(403, code: "FORBIDDEN") })
        let it = await h.manager.enqueue(Self.request)
        let failed = try await Self.until(h, it.id, .failed)
        #expect(failed.error == FlickCode.dlRefused.suffix("This account is not allowed to download."))
        #expect(h.fake.snapshot.creates == 1)
        #expect(h.sleeps.all.isEmpty)
    }

    @Test func pausingStopsAndResumingFinishes() async throws {
        // The second request hangs long enough to pause it.
        let h = try Self.harness(hook: { $0 == 1 ? .hang : nil })
        let it = await h.manager.enqueue(Self.request)
        try await Self.soon { h.fake.snapshot.calls == 2 }
        await h.manager.pause(it.id)
        #expect(await h.manager.item(it.id)?.state == .paused)
        await h.manager.resume(it.id)
        _ = try await Self.until(h, it.id, .done)
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == Self.content)
        #expect(h.fake.snapshot.problems == [])
    }

    @Test func cancellingDeletesThePartialFile() async throws {
        let h = try Self.harness(hook: { $0 >= 1 ? .hang : nil })
        let it = await h.manager.enqueue(Self.request)
        try await Self.soon { h.fake.snapshot.calls == 2 }
        #expect(FileManager.default.fileExists(atPath: h.part(it).path))
        await h.manager.remove(it.id, deleteFile: false)
        #expect(await h.manager.item(it.id) == nil)
        #expect(await h.manager.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: h.part(it).path))
        try await Self.soon { h.fake.snapshot.deletes == 1 }
        #expect(!h.saved.contains(it.id))
        #expect(h.events.all.contains { if case .removed(it.id) = $0 { return true } else { return false } })
    }

    @Test func theSameTitleIsNotQueuedTwice() async throws {
        let h = try Self.harness(hook: { _ in .hang })
        let a = await h.manager.enqueue(Self.request)
        let b = await h.manager.enqueue(Self.request)
        #expect(a.id == b.id)
        #expect(await h.manager.list().count == 1)
        await h.manager.clear()
    }

    // MARK: The guide's rules

    @Test func tooManyDownloadsWaitsWithoutCountingAFailure() async throws {
        // Nine refusals: counted as failures, the eighth would pause the item.
        let h = try Self.harness(create: { $0 <= 9 ? .status(429, code: "TOO_MANY_DOWNLOADS") : nil })
        let it = await h.manager.enqueue(Self.request)
        _ = try await Self.until(h, it.id, .done)
        // backoff(min(0 + 3, 6)) every time: the failure count never moved.
        #expect(h.sleeps.all == Array(repeating: .seconds(4), count: 9))
        #expect(h.fake.snapshot.creates == 10)
        #expect(h.events.all.contains { Self.changed($0)?.note == "Waiting for a free download slot on the server (4 s)" })
    }

    @Test func rateLimitedWaitsForRetryAfter() async throws {
        let h = try Self.harness(hook: { $0 == 1 ? .status(429, code: "RATE_LIMITED", retryAfter: 30) : nil })
        let it = await h.manager.enqueue(Self.request)
        _ = try await Self.until(h, it.id, .done)
        #expect(h.sleeps.all == [.seconds(30)], "Retry-After wins over the 1 s back-off")
        #expect(h.fake.snapshot.creates == 1)
    }

    @Test func sourceChangedRestartsFromZeroAndFailsAfterThree() async throws {
        // The first segment arrives, then the validator never matches again (200, the whole file).
        let h = try Self.harness(hook: { $0 >= 1 ? .whole : nil })
        let it = await h.manager.enqueue(Self.request)
        let failed = try await Self.until(h, it.id, .failed)
        #expect(failed.error == FlickCode.dlChanged.suffix("The file keeps changing on the server."))
        #expect(failed.offset == 0 && failed.size == nil && failed.etag == nil)
        #expect(!FileManager.default.fileExists(atPath: h.part(it).path), "the partial file is deleted")
        #expect(h.fake.snapshot.ranges == ["bytes=0-999", "bytes=1000-1999", "bytes=0-999", "bytes=0-999"])
        #expect(h.fake.snapshot.creates == 3)
        // Each one counts as a failure and waits its back-off; each abandoned grant is released.
        #expect(h.sleeps.all == [.seconds(1), .seconds(2)])
        try await Self.soon { h.fake.snapshot.deletes == 3 }
    }

    @Test func aRecreatedGrantCountsAsAFailure() async throws {
        // Every grant is spent at once: the recreates count, and the item pauses after eight.
        let h = try Self.harness(hook: { $0 >= 1 ? .status(429, code: "QUOTA_EXCEEDED") : nil })
        let it = await h.manager.enqueue(Self.request)
        let paused = try await Self.until(h, it.id, .paused)
        #expect(paused.error == FlickCode.dlRefused.suffix("The server refused the download.") + " Resume it when the connection is back.")
        #expect(h.fake.snapshot.creates == 8)
        #expect(h.sleeps.all == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30), .seconds(30)])
        #expect(h.fake.snapshot.ranges.dropFirst().allSatisfy { $0 == "bytes=1000-1999" }, "always resumed at the local offset")
    }

    @Test func aCompleteRecordFinishesWithoutARequest() async throws {
        // A record left complete by the last run: verified and finished, no byte asked.
        let complete = Self.record(state: .active, offset: 3500)
        let h = try Self.harness(preload: [complete])
        #expect(await h.manager.item(complete.id)?.state == .queued, "an active record is queued again at launch")
        try FileManager.default.createDirectory(at: h.dir, withIntermediateDirectories: true)
        try Self.content.write(to: h.part(complete))
        await h.manager.start()
        _ = try await Self.until(h, complete.id, .done)
        #expect(h.fake.snapshot.calls == 0)
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == Self.content)
    }

    @Test func aRangeNotSatisfiableBeforeTheEndRecreatesTheGrant() async throws {
        // A 416 at the end cannot be reached: `step` finishes as soon as the offset is the size.
        // Before the end, the grant is released and the download goes on with a new one.
        let mid = try Self.harness(hook: { $0 == 1 ? .status(416, code: "RANGE_NOT_SATISFIABLE") : nil })
        let it = await mid.manager.enqueue(Self.request)
        _ = try await Self.until(mid, it.id, .done)
        #expect(mid.fake.snapshot.creates == 2)
        try await Self.soon { mid.fake.snapshot.deletes == 2 }
    }

    @Test func eightFailuresWithoutAByteSoftlyPause() async throws {
        // Seven 502s, then 100 bytes (the counter starts over), then eight failures in a row.
        let h = try Self.harness(hook: { n in
            if n == 7 { return .short(100) }
            return n < 15 ? .status(502, code: "BACKEND_UNAVAILABLE") : nil
        })
        let it = await h.manager.enqueue(Self.request)
        let paused = try await Self.until(h, it.id, .paused)
        #expect(paused.error == "The media server did not answer the Flick server. (FLK-DL-011) Resume it when the connection is back.")
        #expect(h.fake.snapshot.calls == 15, "without the reset it would pause at the eighth request")
        #expect(paused.offset == 100)
        #expect(h.fake.snapshot.creates == 1)
        try await Self.soon { h.fake.snapshot.deletes == 1 }
    }

    @Test func anEmptyFileFails() async throws {
        let h = try Self.harness(create: { _ in .status(400, code: "INVALID_PAYLOAD") })
        let it = await h.manager.enqueue(Self.request)
        let failed = try await Self.until(h, it.id, .failed)
        #expect(failed.error == FlickCode.dlRefused.suffix("The server cannot download this title (it may be empty)."))
        #expect(h.sleeps.all.isEmpty)
    }

    @Test func aFirstCreate404SaysDownloadsAreNotAvailable() async throws {
        let h = try Self.harness(create: { _ in .status(404, code: "DOWNLOAD_NOT_FOUND") })
        let it = await h.manager.enqueue(Self.request)
        let failed = try await Self.until(h, it.id, .failed)
        #expect(failed.error == FlickCode.dlRefused.suffix("Downloads are not available on this server, or the title is gone."))
        #expect(h.fake.snapshot.creates == 1)
    }

    @Test func aBackendNotConfiguredFails() async throws {
        let h = try Self.harness(create: { _ in .status(503, code: "BACKEND_UNAVAILABLE") })
        let it = await h.manager.enqueue(Self.request)
        let failed = try await Self.until(h, it.id, .failed)
        #expect(failed.error == FlickCode.dlMediaServer.suffix("The Flick Server is not connected to this kind of media server."))
        #expect(h.sleeps.all.isEmpty)
    }

    @Test func aWrongFinalSizeRestarts() async throws {
        // Every byte is counted, but the partial file is 100 bytes too long. It grows after
        // `start` (which cuts a longer file to its offset), while the grant is made.
        let record = Self.record(offset: 3500)
        let root = Self.temporaryRoot()
        let part = root.appending(component: "downloads").appending(component: record.tempName)
        let h = try Self.harness(root: root, preload: [record], create: { n in
            if n == 1 { try? FakeFlickDD.content(3600).write(to: part) }
            return nil
        })
        try FileManager.default.createDirectory(at: h.dir, withIntermediateDirectories: true)
        try Self.content.write(to: h.part(record))
        await h.manager.start()
        _ = try await Self.until(h, record.id, .done)
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == Self.content)
        #expect(h.fake.snapshot.creates == 2)
        #expect(h.fake.snapshot.ranges.first == "bytes=0-999", "restarted from zero")
        #expect(h.sleeps.all == [.seconds(1)])
        try await Self.soon { h.fake.snapshot.deletes == 2 }
    }

    @Test func atMostThreeRunAtOnceAndGrantsAreCreatedJustInTime() async throws {
        let h = try Self.harness(hook: { _ in .slow(.milliseconds(20)) })
        var ids: [String] = []
        for n in 1...5 {
            var r = Self.request
            r.itemID = "a\(n)"
            ids.append(await h.manager.enqueue(r).id)
        }
        let states = await h.manager.list().map(\.state)
        #expect(states.filter { $0 == .active }.count == DownloadManager.maxActive)
        #expect(states.filter { $0 == .queued }.count == 2)
        for id in ids { _ = try await Self.until(h, id, .done) }
        let seen = h.fake.snapshot
        #expect(seen.maxRunning <= 3 && seen.maxAlive <= 3, "running \(seen.maxRunning), grants \(seen.maxAlive)")
        #expect(seen.creates == 5)
        #expect(seen.problems == [])
    }

    @Test func pausingReleasesTheGrant() async throws {
        let h = try Self.harness(hook: { $0 == 1 ? .hang : nil })
        let it = await h.manager.enqueue(Self.request)
        try await Self.soon { h.fake.snapshot.calls == 2 }
        await h.manager.pause(it.id)
        try await Self.soon { h.fake.snapshot.deletes == 1 }
        #expect(h.fake.snapshot.deletedTokens == ["tok1"])
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.fake.snapshot.calls == 2, "nothing more is asked once paused")
        let current = await h.manager.item(it.id)
        let paused = try #require(current)
        #expect(paused.state == .paused && paused.error == nil && paused.offset == 1000)
    }

    @Test func oneRequestAtATimePerGrant() async throws {
        // Two downloads side by side, with a retry and slow segments.
        let h = try Self.harness(hook: { $0 == 1 ? .status(502) : .slow(.milliseconds(10)) })
        let a = await h.manager.enqueue(Self.request)
        var other = Self.request
        other.itemID = "e5f6"
        let b = await h.manager.enqueue(other)
        _ = try await Self.until(h, a.id, .done)
        _ = try await Self.until(h, b.id, .done)
        #expect(h.fake.snapshot.problems == [], "never two requests on one grant, never one on a released grant")
    }

    @Test func eachSegmentIsSavedOnceWritten() async throws {
        // What downloads.json says when each request leaves: the segments come well within a second.
        let root = Self.temporaryRoot()
        let saved = Recorder<UInt64>()
        let h = try Self.harness(root: root, hook: { _ in
            let data = (try? Data(contentsOf: root.appending(component: "downloads.json"))) ?? Data()
            let items = (try? JSONStore.decoder.decode([DownloadItem].self, from: data)) ?? []
            saved.append(items.first?.offset ?? 99)
            return nil
        })
        let it = await h.manager.enqueue(Self.request)
        _ = try await Self.until(h, it.id, .done)
        #expect(saved.all == [0, 1000, 2000, 3000])
    }

    // MARK: Review carry-overs

    @Test func aTamperedNameCannotLeaveTheFolder() async throws {
        // downloads.json says the finished file is outside the downloads folder.
        var record = Self.record(state: .done, offset: 3500)
        record.finalName = "../victim.mkv"
        let h = try Self.harness(preload: [record])
        let victim = h.root.appending(component: "victim.mkv")
        try Data("keep".utf8).write(to: victim)
        #expect(await h.manager.fileURL(record.id) == nil)
        #expect(await h.manager.list().first?.missing == true)
        await h.manager.remove(record.id, deleteFile: true)
        #expect(FileManager.default.fileExists(atPath: victim.path))
    }
}
#endif
