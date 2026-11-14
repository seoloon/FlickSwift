import Foundation
import Testing
import FlickCore
@testable import FlickProviders

/// Port of the `#[test]` of `DESK/crates/providers/plex/src/map.rs`, plus the mapping rules around it.
@Suite struct PlexMapTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/plex"))
        return try Data(contentsOf: url)
    }

    @Test func mapsEpisodeMetadataStreamsAndMarkers() throws {
        let env = try JSONDecoder().decode(PlexEnvelope<PlexContainer>.self, from: Self.fixture("episode"))
        let m = env.container.metadata[0]
        let server = ServerID()
        let item = PlexMap.item(server: server, m)
        #expect(item.kind == .episode)
        #expect(item.user.positionMs == 600_000)
        #expect(item.externalIds.tvdb == "555")
        let ep = try #require(item.episode)
        #expect(ep.seasonNumber == 1)
        #expect(ep.episodeNumber == 3)
        #expect(ep.series?.key == "100")
        #expect(try #require(item.images.poster).tag.hasPrefix("/library/metadata/100/thumb"))

        let src = item.sources[0]
        #expect(src.bitrate == 40_000_000)
        let v = try #require(src.primaryVideo)
        #expect(v.range == .dolbyVision(profile: 8, compat: .hdr10, enhancementLayer: false))
        #expect(src.audio[0].codec == .eac3)
        #expect(src.audio[0].spatial == .dolbyAtmos)
        #expect(src.audio[1].codec == .dtsHD)
        #expect(src.subtitles.contains { $0.external && $0.deliveryPath == "/library/streams/77" })

        let mk = PlexMap.markers(m)
        #expect(mk.count == 2)
        #expect(mk[0].kind == .intro)
    }

    @Test func mapsTheRestOfTheEpisode() throws {
        let env = try JSONDecoder().decode(PlexEnvelope<PlexContainer>.self, from: Self.fixture("episode"))
        let item = PlexMap.item(server: ServerID(), env.container.metadata[0])
        #expect(item.id.key == "300")
        #expect(item.title == "Pilot Part 3")
        #expect(item.year == 2021)
        #expect(item.premiereDate?.description == "2021-10-10")
        #expect(item.runtimeMs == 2_700_000)
        #expect(item.communityRating == 8.1)
        #expect(item.officialRating == "TV-14")
        #expect(item.externalIds.imdb == "tt1234567")
        #expect(item.addedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(item.user.lastPlayed == Date(timeIntervalSince1970: 1_712_345_678))
        #expect(item.user.played == false)
        #expect(item.episode?.seriesTitle == "Example Show")
        #expect(item.episode?.season?.key == "200")
        // Episode artwork: the series poster and backdrop, the episode's own still as thumb.
        #expect(item.images.backdrop?.tag == "/library/metadata/100/art/1712000000")
        #expect(item.images.thumb?.tag == "/library/metadata/300/thumb/1712000000")
        #expect(item.credits.map(\.name) == ["Lead Actor", "Some Director"])
        #expect(item.credits[0].role == .actor)
        #expect(item.credits[0].character == "Hero")
        #expect(item.credits[0].person.key == "11")
        #expect(item.credits[1].role == .director)

        let source = item.sources[0]
        #expect(source.id == "4000")
        #expect(source.container == "mkv")
        #expect(source.sizeBytes == 13_500_000_000)
        #expect(source.video[0].bitDepth == 10)
        #expect(source.video[0].isDefault)
        #expect(source.audio[0].isDefault, "selected")
        #expect(source.audio[0].language == "en")
        #expect(source.audio[0].channels == 6)
        #expect(source.subtitles[0].index == 3)
        #expect(source.subtitles[1].index == 10_077, "external subtitle without index: 10000 + stream id")
        #expect(source.subtitles[1].forced)
    }

    @Test func tagsWithoutAnIDGetATagKey() throws {
        let json = #"{"ratingKey":"1","type":"movie","title":"T","Role":[{"tag":"No Id"}]}"#
        let m = try JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8))
        #expect(PlexMap.item(server: ServerID(), m).credits[0].person.key == "tag:No Id")
    }

    @Test func playedFollowsTheKindOfTheItem() throws {
        func item(_ json: String) throws -> MediaItem {
            PlexMap.item(server: ServerID(), try JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8)))
        }
        let movie = try item(#"{"ratingKey":"1","type":"movie","title":"M","viewCount":2}"#)
        #expect(movie.user.played)
        #expect(movie.user.playCount == 2)
        let done = try item(#"{"ratingKey":"2","type":"show","title":"S","leafCount":10,"viewedLeafCount":10,"childCount":3}"#)
        #expect(done.user.played)
        #expect(done.user.unplayedCount == 0)
        #expect(done.childCount == 3)
        let partial = try item(#"{"ratingKey":"3","type":"season","title":"S1","leafCount":10,"viewedLeafCount":4,"parentRatingKey":"2","parentTitle":"Show","index":1}"#)
        #expect(!partial.user.played)
        #expect(partial.user.unplayedCount == 6)
        #expect(partial.childCount == 10)
        #expect(partial.episode?.series?.key == "2")
        #expect(partial.episode?.seriesTitle == "Show")
        #expect(partial.episode?.seasonNumber == 1)
        #expect(partial.episode?.episodeNumber == nil)
    }

    @Test func dynamicRangeFromTheStreamTags() throws {
        func range(_ json: String) throws -> DynamicRange {
            PlexMap.range(try JSONDecoder().decode(PlexStream.self, from: Data(json.utf8)))
        }
        #expect(try range(#"{"id":1,"streamType":1,"colorTrc":"smpte2084"}"#) == .hdr10)
        #expect(try range(#"{"id":1,"streamType":1,"colorTrc":"smpte2084","extendedDisplayTitle":"4K HDR10+"}"#) == .hdr10Plus)
        #expect(try range(#"{"id":1,"streamType":1,"colorTrc":"arib-std-b67"}"#) == .hlg)
        #expect(try range(#"{"id":1,"streamType":1,"colorTrc":"bt709"}"#) == .sdr)
        #expect(try range(#"{"id":1,"streamType":1}"#) == .sdr)
        #expect(try range(#"{"id":1,"streamType":1,"bitDepth":10}"#) == .unknown)
        #expect(try range(#"{"id":1,"streamType":1,"DOVIProfile":5,"DOVIBLCompatID":0}"#) == .dolbyVision(profile: 5, compat: .none, enhancementLayer: false))
        #expect(try range(#"{"id":1,"streamType":1,"DOVIPresent":true,"DOVIBLCompatID":4,"DOVIELPresent":true}"#) == .dolbyVision(profile: nil, compat: .hlg, enhancementLayer: true))
    }

    @Test func librariesAndKinds() throws {
        let server = ServerID()
        func library(_ json: String) throws -> Library {
            PlexMap.library(server: server, try JSONDecoder().decode(PlexDirectory.self, from: Data(json.utf8)))
        }
        let films = try library(#"{"key":"1","type":"movie","title":"Films","composite":"/library/sections/1/composite/9"}"#)
        #expect(films.id.key == "section:1")
        #expect(films.kind == .movies)
        #expect(films.image?.tag == "/library/sections/1/composite/9")
        #expect(try library(#"{"key":"2","type":"show","title":"S"}"#).kind == .shows)
        #expect(try library(#"{"key":"3","type":"artist","title":"M"}"#).kind == .music)
        #expect(try library(#"{"key":"4","type":"photo","title":"P"}"#).kind == .photos)
        #expect(try library(#"{"key":"5","title":"?"}"#).kind == .other)
        #expect(PlexMap.kind("clip") == .video)
        #expect(PlexMap.kind("trailer") == .other)
        #expect(PlexMap.typeNumber(.collection) == 18)
        #expect(PlexMap.typeNumber(.person) == nil)
    }
}
