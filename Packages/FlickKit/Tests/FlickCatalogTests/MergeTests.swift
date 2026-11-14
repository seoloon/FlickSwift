import Foundation
import Testing
import FlickCore
@testable import FlickCatalog

private func movie(_ server: ServerID, _ key: String, imdb: String? = nil, playedAt: Int) -> MediaItem {
    var m = MediaItem(id: ItemRef(server: server, key: key), kind: .movie, title: key)
    m.externalIds = ExternalIds(imdb: imdb)
    m.user.lastPlayed = Date(timeIntervalSince1970: TimeInterval(playedAt))
    return m
}

private func episodeOf(_ server: ServerID, series: String, title: String, playedAt: Int) -> MediaItem {
    var m = MediaItem(id: ItemRef(server: server, key: "ep-\(series)-\(playedAt)"), kind: .episode, title: "Pilot")
    m.user.lastPlayed = Date(timeIntervalSince1970: TimeInterval(playedAt))
    m.episode = EpisodeInfo(series: ItemRef(server: server, key: series), seriesTitle: title)
    return m
}

@Test func sameTitleOnTwoServersIsMergedWithLatestProgress() {
    let a = ServerID(), b = ServerID()
    var newer = movie(b, "b1", imdb: "tt1", playedAt: 200)
    newer.user.positionMs = 99
    let merged = Merge.dedupe([movie(a, "a1", imdb: "tt1", playedAt: 100), newer, movie(b, "b2", playedAt: 0)])
    #expect(merged.count == 2)
    #expect(merged[0].alternates == [ItemRef(server: b, key: "b1")])
    #expect(merged[0].user.positionMs == 99)
}

@Test func itemsWithoutIdsOrOnSameServerAreNotMerged() {
    let a = ServerID()
    let merged = Merge.dedupe([movie(a, "1", imdb: "tt1", playedAt: 0), movie(a, "2", imdb: "tt1", playedAt: 0)])
    #expect(merged.count == 2, "two versions on one server are distinct items")
}

@Test func genresFromSeveralServersAreMergedAndSorted() {
    let merged = Merge.mergeGenres([
        ["Science Fiction", "Action", "Drame"],
        ["action", "Éveil", "science  fiction"],
    ])
    #expect(merged == ["Action", "Drame", "Éveil", "Science Fiction"])
}

@Test func seedsAreTheLatestDistinctTitlesAndEpisodesCountForTheirSeries() {
    let s = ServerID()
    let watched = [
        movie(s, "Old Movie", playedAt: 10),
        episodeOf(s, series: "show1", title: "Some Show", playedAt: 50),
        episodeOf(s, series: "show1", title: "Some Show", playedAt: 40),
        movie(s, "New Movie", playedAt: 60),
        MediaItem(id: ItemRef(server: s, key: "never"), kind: .movie, title: "Never Watched"),
    ]
    let seeds = Merge.recentSeeds(watched, count: 3)
    #expect(seeds.map(\.title) == ["New Movie", "Some Show", "Old Movie"])
    #expect(seeds[1].id == ItemRef(server: s, key: "show1"))
}

@Test func recommendationsSkipWatchedTitlesRepeatsAndThinRows() {
    let s = ServerID()
    func seed(_ key: String, _ title: String) -> Merge.Seed { Merge.Seed(id: ItemRef(server: s, key: key), title: title) }
    func plain(_ key: String) -> MediaItem { MediaItem(id: ItemRef(server: s, key: key), kind: .movie, title: key) }
    var seen = plain("seen")
    seen.user.played = true
    let rows = Merge.recommendationRows(
        [
            (seed("a", "Alpha"), [plain("m1"), seen, plain("Alpha"), plain("m2"), plain("m3")]),
            (seed("b", "Beta"), [plain("m1"), plain("m4"), plain("m5")]),
            (seed("c", "Gamma"), [plain("m6")]),
        ],
        perRow: 20
    )
    #expect(rows.count == 1, "Beta is left with 2 new titles and Gamma with 1: too thin")
    #expect(rows[0].title == "Because you watched Alpha")
    #expect(rows[0].items.map(\.id.key) == ["m1", "m2", "m3"])
}

@Test func titlesFromTwoServersAreOrderedTogether() {
    let a = ServerID(), b = ServerID()
    func mk(_ s: ServerID, _ t: String) -> MediaItem { MediaItem(id: ItemRef(server: s, key: t), kind: .movie, title: t) }
    var items = [mk(a, "Zodiac"), mk(b, "alien"), mk(a, "Memento")]
    Merge.sortByTitle(&items, order: .ascending)
    #expect(items.map(\.title) == ["alien", "Memento", "Zodiac"])
    Merge.sortByTitle(&items, order: .descending)
    #expect(items[0].title == "Zodiac")
}

@Test func continueWatchingRowsAreMergedByRecency() {
    let a = ServerID(), b = ServerID()
    func row(_ items: [MediaItem]) -> HomeRow { HomeRow(kind: .continueWatching, title: "x", items: items) }
    let rows = Merge.mergeRows(
        [
            ("A", [row([movie(a, "old", playedAt: 1)])]),
            ("B", [row([movie(b, "new", playedAt: 5)])]),
        ],
        multi: true
    )
    #expect(rows.count == 1)
    #expect(rows[0].items[0].id.key == "new")
}
