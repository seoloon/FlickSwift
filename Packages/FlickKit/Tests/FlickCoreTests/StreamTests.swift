import Foundation
import Testing
@testable import FlickCore

@Test func dtsProfiles() {
    #expect(AudioCodec.parse("dts", profile: "DTS-HD MA") == .dtsHD)
    #expect(AudioCodec.parse("dca", profile: "ma") == .dtsHD)
    #expect(AudioCodec.parse("dts", profile: "DTS:X") == .dtsHD)
    #expect(AudioCodec.parse("dts", profile: nil) == .dts)
    #expect(AudioCodec.parse("dca", profile: "dts") == .dts)
}

@Test func spdifBandwidth() {
    #expect(BitstreamFormat.ac3.fitsSPDIF)
    #expect(!BitstreamFormat.trueHD.fitsSPDIF)
    #expect(!BitstreamFormat.eac3.fitsSPDIF)
}

@Test func scope4kIs4k() {
    let v = VideoStream(
        index: 0,
        codec: .hevc,
        profile: nil,
        level: nil,
        width: 3840,
        height: 1606,
        bitDepth: 10,
        frameRate: nil,
        bitrate: nil,
        range: .hdr10,
        interlaced: false,
        title: nil,
        isDefault: true
    )
    #expect(v.resolutionLabel == "4K")
}

private func json<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

@Test func codecsKeepTheDesktopJSONShape() throws {
    #expect(try json(VideoCodec.h264) == #""h264""#)
    #expect(try json(VideoCodec.other("prores")) == #"{"other":"prores"}"#)
    #expect(try json(AudioCodec.dtsHD) == #""dtshd""#)
    #expect(try json(BitstreamFormat.dtsHD) == #""dts-hd""#)
    #expect(try json(SpatialAudio.dolbyAtmos) == #""dolby-atmos""#)
    #expect(try JSONDecoder().decode(AudioCodec.self, from: Data(#"{"other":"wma"}"#.utf8)) == .other("wma"))
    #expect(try JSONDecoder().decode(SubtitleFormat.self, from: Data(#""webvtt""#.utf8)) == .webVTT)
}

@Test func dynamicRangeIsTaggedByKind() throws {
    #expect(try json(DynamicRange.hdr10Plus) == #"{"kind":"hdr10-plus"}"#)
    let dv = DynamicRange.dolbyVision(profile: 8, compat: .hdr10, enhancementLayer: false)
    #expect(try json(dv) == #"{"compat":"hdr10","enhancementLayer":false,"kind":"dolby-vision","profile":8}"#)
    let back = try JSONDecoder().decode(DynamicRange.self, from: Data(#"{"kind":"dolby-vision","profile":null,"compat":"none","enhancementLayer":true}"#.utf8))
    #expect(back == .dolbyVision(profile: nil, compat: .none, enhancementLayer: true))
    #expect(DynamicRange.fromJellyfinRangeType("DOVIWithEL") == .dolbyVision(profile: nil, compat: .hdr10, enhancementLayer: true))
}
