import Foundation
import Testing
import FlickCore
@testable import FlickProviders

/// Port of the `#[test]`s of `DESK/crates/providers/jellyfin/src/profile.rs`.
@Suite struct JellyfinProfileTests {
    private static func profile() -> ClientProfile {
        ClientProfile(
            name: "t", maxBitrate: nil,
            videoCodecs: [.h264, .hevc, .av1],
            audioCodecs: [.trueHD, .dtsHD, .aac],
            containers: ["mkv", "mp4"],
            subtitleFormats: [.pgs, .srt],
            maxWidth: 7680, maxHeight: 4320, maxAudioChannels: 8
        )
    }

    @Test func directPlayProfileListsHDAudioAndHEVC() {
        let v = JellyfinDeviceProfile.make(Self.profile())
        let dp = v["DirectPlayProfiles"][0]
        #expect(dp["Container"] == "mkv,mp4")
        #expect(dp["VideoCodec"].string?.contains("hevc") == true)
        let a = dp["AudioCodec"].string ?? ""
        #expect(a.contains("truehd") && a.contains("dts"))
        #expect(v["TranscodingProfiles"][0]["MaxAudioChannels"] == "8")
    }

    @Test func hdrRangesDeclaredForHEVC() throws {
        let v = JellyfinDeviceProfile.make(Self.profile())
        let hevc = try #require(v["CodecProfiles"].array?.first { $0["Codec"] == "hevc" })
        #expect(hevc["Conditions"][0]["Value"].string?.contains("DOVIWithHDR10") == true)
    }

    @Test func pgsIsEmbedOnly() throws {
        let v = JellyfinDeviceProfile.make(Self.profile())
        let subs = try #require(v["SubtitleProfiles"].array)
        #expect(!subs.contains { $0["Format"] == "pgssub" && $0["Method"] == "External" })
        #expect(subs.contains { $0["Format"] == "srt" && $0["Method"] == "External" })
    }
}
