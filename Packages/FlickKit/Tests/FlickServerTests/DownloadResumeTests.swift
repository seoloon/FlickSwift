#if !os(tvOS)
import Foundation
import Testing
import FlickStorage
@testable import FlickServer

// Resume after a kill (review focus 3: the saved offset never exceeds the
// bytes on disk) and the background segments (D-C5-3).
@Suite struct DownloadResumeTests {
    typealias T = DownloadManagerTests

    static func write(_ bytes: Int, to h: T.Harness, for item: DownloadItem) throws {
        try FileManager.default.createDirectory(at: h.dir, withIntermediateDirectories: true)
        try T.content.prefix(bytes).write(to: h.part(item))
    }

    @Test func relaunchResumesFromThePartFileSize() async throws {
        // A longer partial file: the bytes past the saved offset were never accounted for.
        // The first request hangs, so what `start` did is all there is to see.
        let longer = T.record(offset: 2000)
        let a = try T.harness(preload: [longer], hook: { $0 == 0 ? .hang : nil })
        try Self.write(2500, to: a, for: longer)
        await a.manager.start()
        #expect(DownloadFiles.size(of: a.part(longer)) == 2000, "truncated to the offset")
        #expect(await a.manager.item(longer.id)?.offset == 2000)
        try await T.soon { a.fake.snapshot.calls == 1 }
        #expect(a.fake.snapshot.ranges == ["bytes=2000-2999"])
        await a.manager.clear()

        // A shorter one: the offset is past the bytes on disk, so it starts over.
        let shorter = T.record(offset: 2000)
        let b = try T.harness(preload: [shorter], hook: { $0 == 0 ? .hang : nil })
        try Self.write(1500, to: b, for: shorter)
        await b.manager.start()
        #expect(await b.manager.item(shorter.id)?.offset == 0)
        let saved = try JSONStore.decoder.decode([DownloadItem].self, from: Data(b.saved.utf8))
        #expect(saved.map(\.offset) == [0], "the saved offset never exceeds the bytes on disk")
        try await T.soon { b.fake.snapshot.calls == 1 }
        #expect(b.fake.snapshot.ranges == ["bytes=0-999"])
        await b.manager.clear()
    }

    @Test func aFinishedBackgroundSegmentIsAppendedAfterRelaunch() async throws {
        // The app was killed at 2 000 bytes; the system finished the segment 2000-2999 alone.
        let record = T.record(offset: 2000)
        let h = try T.harness(preload: [record])
        try Self.write(2000, to: h, for: record)
        try h.fake.leavePending(id: record.id, start: 2000, end: 2999)
        await h.manager.start()
        _ = try await T.until(h, record.id, .done)
        #expect(h.fake.snapshot.ranges == ["bytes=3000-3499"], "the finished segment is not asked again")
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == T.content)
        #expect(h.fake.snapshot.pending.isEmpty)
    }

    @Test func orphanedPendingResultsAreDroppedAtStart() async throws {
        // Segments the system finished for a download that is done now, or no longer listed.
        let done = T.record(state: .done, offset: 3500)
        let h = try T.harness(preload: [done])
        let gone = String(repeating: "f", count: 32)
        try h.fake.leavePending(id: done.id, start: 0, end: 999)
        try h.fake.leavePending(id: gone, start: 1000, end: 1999)
        let bodies = h.fake.snapshot.pending.values.map(\.body)
        await h.manager.start()
        #expect(h.fake.snapshot.pending.isEmpty)
        #expect(bodies.allSatisfy { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }, "their files are deleted")
    }

    @Test func aFileRenamedBeforeACrashIsFoundAgain() async throws {
        // Killed between the rename in `finish` and the save: no `.part`, the file under its final name.
        var record = T.record(offset: 3500)
        record.filename = "The Long Night (2021).mkv"
        let h = try T.harness(preload: [record])
        try FileManager.default.createDirectory(at: h.dir, withIntermediateDirectories: true)
        try T.content.write(to: h.dir.appending(component: "The Long Night (2021).mkv"))
        await h.manager.start()
        let found = try #require(await h.manager.item(record.id))
        #expect(found.state == .done && found.finalName == "The Long Night (2021).mkv")
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.fake.snapshot.creates == 0, "nothing is downloaded again")
    }

    @Test func backgroundSegmentsUseTheLargestRange() async throws {
        let json = #"{"url":"/api/v1/downloads/D1/file","download_id":"D1","token":"tok1","size":3500,"filename":"x.mkv","etag":"e1","chunk_bytes":1000,"max_range_bytes":64000}"#
        let grant = try JSONDecoder().decode(Grant.self, from: Data(json.utf8))
        #expect(DownloadManager.segmentEnd(grant: grant, offset: 0, appActive: true) == 999)
        #expect(DownloadManager.segmentEnd(grant: grant, offset: 3000, appActive: true) == 3499, "never past the file")
        #expect(DownloadManager.segmentEnd(grant: grant, offset: 0, appActive: false) == 3499)
        let small = try JSONDecoder().decode(Grant.self, from: Data(json.replacingOccurrences(of: "64000", with: "500").utf8))
        #expect(DownloadManager.segmentEnd(grant: small, offset: 0, appActive: false) == 999, "never less than a chunk")
        let none = try JSONDecoder().decode(Grant.self, from: Data(json.replacingOccurrences(of: #","max_range_bytes":64000"#, with: "").utf8))
        #expect(DownloadManager.segmentEnd(grant: none, offset: 0, appActive: false) == 999)
        let huge = try JSONDecoder().decode(Grant.self, from: Data(json.replacingOccurrences(of: "64000", with: "\(UInt64.max)").utf8))
        #expect(DownloadManager.segmentEnd(grant: huge, offset: 3000, appActive: false) == 3499, "a hostile range never overflows")
        let hugeChunk = try JSONDecoder().decode(Grant.self, from: Data(json.replacingOccurrences(of: #""chunk_bytes":1000"#, with: #""chunk_bytes":\#(UInt64.max)"#).utf8))
        #expect(DownloadManager.segmentEnd(grant: hugeChunk, offset: 1, appActive: true) == 3499)

        // The manager asks for one large range once the app is in the background.
        let h = try T.harness()
        await h.manager.setAppActive(false)
        let it = await h.manager.enqueue(T.request)
        _ = try await T.until(h, it.id, .done)
        #expect(h.fake.snapshot.ranges == ["bytes=0-3499"])
        #expect(try Data(contentsOf: h.dir.appending(component: "The Long Night (2021).mkv")) == T.content)
    }
}
#endif
