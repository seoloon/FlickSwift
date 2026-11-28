#if !os(tvOS)
import Testing
import FlickServer
@testable import FlickUI

// `StatusBars.tsx` lines and `DownloadEvents.tsx` reactions.
@MainActor @Suite struct StatusBarsTests {
    private func item(_ id: String, _ state: DownloadState, title: String = "Show", subtitle: String? = nil,
                      offset: UInt64 = 0, size: UInt64? = nil, speed: UInt64? = nil, created: Int64 = 0) -> DownloadItem {
        var d = DownloadItem(NewDownload(backend: .jellyfin, itemID: id, itemRef: "s:\(id)", title: title, subtitle: subtitle, kind: .episode), nowMs: created)
        d.id = id
        d.state = state
        d.offset = offset
        d.size = size
        d.speed = speed
        return d
    }

    @Test func theBarNamesTheFirstRunningDownloadAndCountsTheRest() {
        #expect(StatusBars.summary([:]) == nil)
        #expect(StatusBars.summary(["a": item("a", .done)]) == nil, "nothing runs or waits")
        let waiting = StatusBars.summary(["a": item("a", .queued)])
        #expect(waiting?.name == "Starting downloads…" && waiting?.more == 0 && waiting?.percent == 0)

        let running = StatusBars.summary([
            "a": item("a", .active, subtitle: "S01E02", offset: 500, size: 1000, speed: 100, created: 2),
            "b": item("b", .active, title: "Other", created: 1),
            "c": item("c", .queued),
        ])
        #expect(running?.name == "Other", "the oldest running one")
        #expect(running?.more == 2)
        let single = StatusBars.summary(["a": item("a", .active, subtitle: "S01E02", offset: 500, size: 1000, speed: 100)])
        #expect(single?.name == "Show · S01E02" && single?.percent == 50)
        #expect(single?.parts == ["500 B / 1000 B", "100 B/s", "5 s left"])
    }

    @Test func aFinishedOrFailedDownloadToastsAndLibrariesFollow() {
        let active = item("a", .active), done = item("a", .done, subtitle: "S01E02"), failed = { () -> DownloadItem in
            var d = item("a", .failed); d.error = "boom"; return d
        }()
        #expect(DownloadsService.reaction(before: nil, after: active) == .init(), "a new download is quiet")
        #expect(DownloadsService.reaction(before: active, after: active) == .init())
        let finished = DownloadsService.reaction(before: active, after: done)
        #expect(finished.reloadLibraries && finished.toast?.message == "Downloaded: Show" && finished.toast?.detail == "S01E02")
        let broke = DownloadsService.reaction(before: active, after: failed)
        #expect(!broke.reloadLibraries && broke.toast?.message == "Download failed: Show" && broke.toast?.detail == "boom")
        #expect(DownloadsService.reaction(before: done, after: active).reloadLibraries, "leaving done")
        #expect(DownloadsService.reaction(before: done, after: nil).reloadLibraries && DownloadsService.reaction(before: done, after: nil).toast == nil, "removed")
    }
}
#endif
