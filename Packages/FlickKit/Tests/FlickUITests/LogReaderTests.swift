import Testing
import Foundation
@testable import FlickUI

@Suite struct LogReaderTests {
    private func entry(_ seq: Int, _ category: String = "playback", _ level: LogLevel = .info, message: String = "m") -> LogEntry {
        LogEntry(seq: seq, time: Date(timeIntervalSince1970: Double(seq)), level: level, category: category, message: message)
    }

    @Test func areasMatchTheirCategories() {
        #expect(LogArea.decisions.matches("playback") && !LogArea.decisions.matches("mpv"))
        for c in ["avplayer", "airplay", "player"] { #expect(LogArea.player.matches(c)) }
        #expect(LogArea.engine.matches("mpv") && LogArea.servers.matches("provider"))
        #expect(LogArea.capabilities.matches("capabilities") && LogArea.watch.matches("flicksync") && LogArea.library.matches("catalog"))
        #expect(LogArea.cache.matches("storage") && LogArea.cache.matches("images") && !LogArea.cache.matches("catalog"))
        #expect(LogArea.all.matches("anything"))
    }

    @Test func onlyLevelsAtOrAboveTheDetailAreShown() {
        let all = [entry(1, "playback", .debug), entry(2, "playback", .info), entry(3, "playback", .warn), entry(4, "playback", .error)]
        #expect(LogReader.shown(all, area: .all, detail: "info").map(\.seq) == [4, 3, 2])
        #expect(LogReader.shown(all, area: .all, detail: "debug").map(\.seq) == [4, 3, 2, 1])
        #expect(LogReader.shown(all, area: .all, detail: "trace").count == 4)
        #expect(LogReader.shown(all, area: .engine, detail: "trace").isEmpty)
    }

    @Test func theNewestFiveHundredComeFirst() {
        let all = (1...600).map { entry($0) }
        let shown = LogReader.shown(all, area: .all, detail: "info")
        #expect(shown.count == 500 && shown.first?.seq == 600 && shown.last?.seq == 101)
    }

    @Test func displayedEntriesAreRedacted() {
        let shown = LogReader.shown([self.entry(1, message: "GET /x?token=abc&a=1")], area: .all, detail: "info")
        #expect(shown.first?.message == "GET /x?token=***&a=1")
    }
}
