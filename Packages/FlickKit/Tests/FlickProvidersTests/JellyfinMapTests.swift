import Foundation
import Testing
import FlickCore
@testable import FlickProviders

/// Port of the `#[test]`s of `DESK/crates/providers/jellyfin/src/map.rs`.
@Suite struct JellyfinMapTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/jellyfin"))
        return try Data(contentsOf: url)
    }

    @Test func mapsEpisodeWithSourcesAndInheritedArt() throws {
        let dto = try JSONDecoder().decode(BaseItemDto.self, from: Self.fixture("episode"))
        let server = ServerID()
        let item = JellyfinMap.item(server: server, dto)
        #expect(item.kind == .episode)
        #expect(item.runtimeMs == 3_000_000)
        #expect(item.user.positionMs == 1_200_000)
        let ep = try #require(item.episode)
        #expect(ep.seasonNumber == 2)
        #expect(ep.episodeNumber == 5)
        // poster comes from the series, still becomes the thumb
        #expect(item.images.poster?.item.key == "series1")
        #expect(item.images.thumb?.kind == .thumb)
        #expect(item.images.backdrop?.item.key == "series1")

        let src = item.sources[0]
        let v = try #require(src.primaryVideo)
        #expect(v.codec == .hevc)
        #expect(v.range == .dolbyVision(profile: 8, compat: .hdr10, enhancementLayer: false))
        #expect(src.audio[0].codec == .trueHD)
        #expect(src.audio[0].spatial == .dolbyAtmos)
        #expect(src.audio[1].codec == .dtsHD)
        #expect(src.subtitles[0].format == .pgs)
        #expect(src.subtitles[1].forced)
    }

    @Test func mapsTheRestOfTheEpisode() throws {
        let dto = try JSONDecoder().decode(BaseItemDto.self, from: Self.fixture("episode"))
        let server = ServerID()
        let item = JellyfinMap.item(server: server, dto)
        #expect(item.title == "The Long Night")
        #expect(item.premiereDate?.description == "2019-04-28")
        #expect(item.addedAt == Date(timeIntervalSince1970: 1_704_190_272))
        #expect(item.user.lastPlayed == Date(timeIntervalSince1970: 1_706_817_600))
        #expect(item.user.favorite)
        #expect(item.studios == ["HBO"])
        #expect(item.externalIds == ExternalIds(imdb: "tt0000001", tmdb: nil, tvdb: "123"))
        #expect(item.credits.count == 2)
        #expect(item.credits[0].character == "Arya")
        #expect(item.credits[0].role == .actor)
        #expect(item.credits[0].image?.tag == "Primary/pt1")
        #expect(item.credits[1].character == nil)
        #expect(item.credits[1].role == .director)
        #expect(item.episode?.series == ItemRef(server: server, key: "series1"))
        #expect(item.episode?.seriesTitle == "Example Show")
        #expect(item.images.thumb?.tag == "Primary/ptag")
        #expect(item.images.thumb?.item.key == "ep1")
        #expect(item.images.thumb?.blurhash == "LEHV6nWB2yk8pyo0adR*.7kCMdnj")
        #expect(item.images.poster?.tag == "Primary/stag")
        #expect(item.images.logo?.tag == "Logo/ltag")
        #expect(item.sources[0].subtitles[1].deliveryPath == "/Videos/ep1/ms1/Subtitles/4/0/Stream.srt")
        #expect(item.sources[0].subtitles[1].external)
        #expect(item.sources[0].sizeBytes == 9_876_543_210)
    }

    @Test func segmentsMapToMarkers() throws {
        let s = MediaSegmentDto(type: "Intro", startTicks: 10_000_000, endTicks: 900_000_000)
        let m = try #require(JellyfinMap.marker(s))
        #expect(m.kind == .intro)
        #expect(m.startMs == 1000)
        #expect(m.endMs == 90_000)
        #expect(JellyfinMap.marker(MediaSegmentDto(type: "Unknown", startTicks: 0, endTicks: 1)) == nil)
        #expect(JellyfinMap.marker(MediaSegmentDto(type: "Outro", startTicks: 0, endTicks: 1))?.kind == .credits)
    }

    @Test func dateTimesKeepSevenFractionDigitsAndOffsets() {
        #expect(JellyfinMap.parseDateTime("2024-02-01T20:00:00.0000000Z") == Date(timeIntervalSince1970: 1_706_817_600))
        #expect(JellyfinMap.parseDateTime("2024-02-01T22:00:00+02:00") == Date(timeIntervalSince1970: 1_706_817_600))
        #expect(JellyfinMap.parseDateTime("nope") == nil)
        #expect(JellyfinMap.parseDate("1956-07-09T00:00:00Z")?.description == "1956-07-09")
        #expect(JellyfinMap.parseDate("1956") == nil)
    }

    @Test func kindsAndLibraries() {
        #expect(JellyfinMap.kind("BoxSet") == .collection)
        #expect(JellyfinMap.kind("UserView") == .folder)
        #expect(JellyfinMap.kind("Whatever") == .other)
        #expect(JellyfinMap.itemTypeName(.collection) == "BoxSet")
        #expect(JellyfinMap.itemTypeName(.other) == nil)
        #expect(JellyfinMap.ticksToMs(-5) == 0)
    }
}
