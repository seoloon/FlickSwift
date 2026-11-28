#if !os(tvOS)
import Testing
import FlickServer
@testable import FlickUI

// Port of DESK `ui/src/features/downloads/format.test.ts`.

private func item(_ id: String = "a", _ state: DownloadState = .active, _ edit: (inout DownloadItem) -> Void = { _ in }) -> DownloadItem {
    var d = DownloadItem(NewDownload(backend: .jellyfin, itemID: "x", itemRef: "s:x", title: "The Long Night", kind: .movie), nowMs: 0)
    d.id = id
    d.state = state
    edit(&d)
    return d
}

@Suite struct DownloadFormatTests {
    @Test func formatsSizes() {
        #expect(DownloadFormat.bytes(0) == "0 B")
        #expect(DownloadFormat.bytes(1536) == "1.5 KB")
        #expect(DownloadFormat.bytes(4_831_838_208) == "4.5 GB")
        #expect(DownloadFormat.bytes(250 * 1024 * 1024) == "250 MB")
    }

    @Test func computesProgress() {
        #expect(DownloadFormat.percent(item { $0.offset = 50; $0.size = 200 }) == 25)
        #expect(DownloadFormat.percent(item { $0.offset = 0; $0.size = nil }) == 0)
        #expect(DownloadFormat.percent(item("a", .done) { $0.offset = 0; $0.size = 5 }) == 100)
        #expect(DownloadFormat.percent(item { $0.offset = 999; $0.size = 100 }) == 100)
    }

    @Test func saysWhatIsGoingOn() {
        #expect(DownloadFormat.state(item("a", .queued)) == "Waiting to start")
        #expect(DownloadFormat.state(item { $0.offset = 1024; $0.size = 4096; $0.speed = 2048 }) == "1.0 KB of 4.0 KB · 2.0 KB/s · 2 s left")
        #expect(DownloadFormat.state(item { $0.note = "Connection problem, retrying (3 s)" }) == "Connection problem, retrying (3 s)")
        #expect(DownloadFormat.state(item("a", .paused) { $0.offset = 50; $0.size = 100 }) == "Paused · 50 %")
        #expect(DownloadFormat.state(item("a", .failed) { $0.error = "No." }) == "No.")
        #expect(DownloadFormat.state(item("a", .done) { $0.size = 1024; $0.missing = true }) == "The file is no longer there")
    }

    @Test func estimatesTheTimeLeft() {
        #expect(DownloadFormat.eta(0) == "1 s")
        #expect(DownloadFormat.eta(45) == "45 s")
        #expect(DownloadFormat.eta(61) == "2 min")
        #expect(DownloadFormat.eta(3900) == "1 h 05")
        #expect(DownloadFormat.remaining(item { $0.offset = 100; $0.size = 1100; $0.speed = 100 }) == 10)
        #expect(DownloadFormat.remaining(item { $0.offset = 100; $0.size = 1100; $0.speed = nil }) == nil)
        #expect(DownloadFormat.remaining(item("a", .paused) { $0.offset = 100; $0.size = 1100; $0.speed = 100 }) == nil)
    }

    @Test func estimatesTheTimeLeftForTheWholeQueue() {
        let running = item("a") { $0.offset = 0; $0.size = 1000; $0.speed = 100 }
        let waiting = item("b", .queued) { $0.size = 1000 }
        #expect(DownloadFormat.totalRemaining([running, waiting]) == 20)
        #expect(DownloadFormat.totalRemaining([item("c", .done) { $0.size = 5 }]) == nil)
        #expect(DownloadFormat.totalRemaining([running, item("d", .queued) { $0.size = nil }]) == nil)
        #expect(DownloadFormat.totalRemaining([waiting]) == nil)
    }

    @Test func listsRunningDownloadsFirst() {
        let sorted = DownloadFormat.sorted([
            item("d", .done) { $0.createdMs = 9 },
            item("q", .queued) { $0.createdMs = 1 },
            item("a2", .active) { $0.createdMs = 1 },
            item("a1", .active) { $0.createdMs = 5 },
        ])
        #expect(sorted.map(\.id) == ["a1", "a2", "q", "d"])
    }
}
#endif
