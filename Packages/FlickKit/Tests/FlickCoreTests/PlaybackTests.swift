import Foundation
import Testing
@testable import FlickCore

private func object(_ value: some Encodable) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Test func deliveryRequestJSONMatchesTheDesktop() throws {
    let wire = #"{"type":"transcode","video":"hevc","audio":{"other":"wma"},"maxBitrate":8000000,"maxWidth":1920,"audioChannels":2,"burnSubtitle":3}"#
    let decoded = try JSONDecoder().decode(DeliveryRequest.self, from: Data(wire.utf8))
    #expect(decoded == .transcode(video: .hevc, audio: .other("wma"), maxBitrate: 8_000_000, maxWidth: 1920, audioChannels: 2, burnSubtitle: 3))
    let back = try JSONDecoder().decode(DeliveryRequest.self, from: JSONEncoder().encode(decoded))
    #expect(back == decoded)
    let encoded = try object(decoded)
    #expect(encoded["type"] as? String == "transcode")
    #expect(encoded["maxBitrate"] as? Int == 8_000_000)

    let sparse = try JSONDecoder().decode(DeliveryRequest.self, from: Data(#"{"type":"transcode"}"#.utf8))
    #expect(sparse == .transcode(video: nil, audio: nil, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: nil))

    #expect(try object(DeliveryRequest.direct) as NSDictionary == ["type": "direct"])
    #expect(try object(DeliveryRequest.remux(container: "ts")) as NSDictionary == ["type": "remux", "container": "ts"])
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(DeliveryRequest.self, from: Data(#"{"type":"warp"}"#.utf8)) }
}

@Test func videoPlanJSONUsesTheModeTag() throws {
    #expect(try object(VideoOutputPlan.sdr) as NSDictionary == ["mode": "sdr"])
    #expect(try object(VideoOutputPlan.toneMapToSDR(reason: "SDR display")) as NSDictionary == ["mode": "toneMapToSdr", "reason": "SDR display"])
    #expect(try object(VideoOutputPlan.hdrPassthrough(format: "HDR10")) as NSDictionary == ["mode": "hdrPassthrough", "format": "HDR10"])
    #expect(try object(VideoOutputPlan.dolbyVisionReshape(output: "PQ")) as NSDictionary == ["mode": "dolbyVisionReshape", "output": "PQ"])
    let plans: [VideoOutputPlan] = [.sdr, .hdrPassthrough(format: "HLG"), .toneMapToSDR(reason: "r"), .dolbyVisionReshape(output: "SDR"), .serverDetermined]
    for plan in plans {
        #expect(try JSONDecoder().decode(VideoOutputPlan.self, from: JSONEncoder().encode(plan)) == plan)
    }
}

@Test func audioAndSubtitlePlansRoundTripWithTheModeTag() throws {
    let audio: [AudioOutputPlan] = [
        .bitstream(format: .trueHD, device: "hdmi", reencoded: false),
        .pcm(sourceChannels: 8, outputChannels: 2, downmix: true, spatialLost: true), .serverDetermined, .none,
    ]
    for plan in audio {
        #expect(try JSONDecoder().decode(AudioOutputPlan.self, from: JSONEncoder().encode(plan)) == plan)
    }
    #expect(try object(AudioOutputPlan.bitstream(format: .dtsHD, device: "d", reencoded: true)) as NSDictionary
        == ["mode": "bitstream", "format": "dts-hd", "device": "d", "reencoded": true])
    #expect(try object(AudioOutputPlan.pcm(sourceChannels: 6, outputChannels: 2, downmix: true, spatialLost: false))["sourceChannels"] as? Int == 6)

    let subtitles: [SubtitlePlan] = [.none, .local(index: 4, external: true), .burnIn(index: 2)]
    for plan in subtitles {
        #expect(try JSONDecoder().decode(SubtitlePlan.self, from: JSONEncoder().encode(plan)) == plan)
    }
    #expect(try object(SubtitlePlan.burnIn(index: 2)) as NSDictionary == ["mode": "burnIn", "index": 2])
}

@Test func playbackDecisionRoundTrips() throws {
    let decision = PlaybackDecision(
        label: .localDecode, sourceID: "s", delivery: .direct, videoStream: 0, audioStream: 1,
        video: .sdr, audio: .none, subtitles: .none, hardwareDecode: true, engine: .native,
        reasons: [DecisionReason(code: "engine-native-dv", severity: .info, message: "m")]
    )
    #expect(try JSONDecoder().decode(PlaybackDecision.self, from: JSONEncoder().encode(decision)) == decision)
    #expect(try object(decision)["engine"] as? String == "native")
    #expect(ServerPolicy.permissive.transcodeAllowed && ServerPolicy.permissive.serverReasons.isEmpty)
}
