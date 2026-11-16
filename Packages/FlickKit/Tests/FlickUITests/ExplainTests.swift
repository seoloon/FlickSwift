import Testing
import FlickCore
@testable import FlickUI

// `Explain`: the plain-language texts of `DESK/ui/src/features/player/explain.ts`.
@Suite struct ExplainTests {
    private func decision(_ label: StrategyLabel = .localDecode, video: VideoOutputPlan, audio: AudioOutputPlan, engine: EngineKind = .mpv) -> PlaybackDecision {
        PlaybackDecision(label: label, sourceID: "src", delivery: .direct, video: video, audio: audio, subtitles: .none, engine: engine)
    }

    /// The wording is literal: it never claims more than the decision states.
    /// A Dolby Vision reshape is not Dolby Vision on the display.
    @Test func explainNeverClaimsMoreThanTheDecision() {
        let dv = Explain.summary(decision(video: .dolbyVisionReshape(output: "SDR"), audio: .pcm(sourceChannels: 6, outputChannels: 2, downmix: true, spatialLost: true)))
        #expect(dv.video == "Dolby Vision processed locally, output as SDR")
        #expect(dv.audio == "5.1 mixed down to Stereo (Atmos/DTS:X objects not reproduced)")
        #expect(dv.strategy.title == "Local Decode")
        #expect(dv.strategy.body == "The original file is streamed untouched; this device converts it for your screen or speakers.")

        #expect(Explain.videoText(.sdr) == "SDR")
        #expect(Explain.videoText(.hdrPassthrough(format: "HDR10")) == "HDR10 sent to the display")
        #expect(Explain.videoText(.toneMapToSDR(reason: "the display is SDR")) == "HDR converted to SDR (the display is SDR)")
        #expect(Explain.videoText(.serverDetermined) == "Chosen by the server's transcoder")

        #expect(Explain.audioText(.bitstream(format: .trueHD, device: "AVR", reencoded: false)) == "Dolby TrueHD passed through to AVR")
        #expect(Explain.audioText(.bitstream(format: .eac3, device: "AVR", reencoded: false)) == "Dolby Digital+ passed through to AVR")
        #expect(Explain.audioText(.bitstream(format: .dtsHD, device: "AVR", reencoded: false)) == "DTS-HD passed through to AVR")
        #expect(Explain.audioText(.bitstream(format: .ac3, device: "TV", reencoded: true)) == "Re-encoded to Dolby Digital for TV")
        #expect(Explain.audioText(.pcm(sourceChannels: 2, outputChannels: 2, downmix: false, spatialLost: false)) == "Stereo decoded")
        #expect(Explain.audioText(.pcm(sourceChannels: 8, outputChannels: 8, downmix: false, spatialLost: false)) == "7.1 decoded")
        #expect(Explain.audioText(.serverDetermined) == "Chosen by the server's transcoder")
        #expect(Explain.audioText(.none) == "No audio")

        #expect(Explain.strategy(.directPlay).title == "Direct Play")
        #expect(Explain.strategy(.directPlay).body == "The original file is streamed untouched and played as-is.")
        #expect(Explain.strategy(.directStream).title == "Direct Stream")
        #expect(Explain.strategy(.directStream).body == "The server repackages the file without re-encoding. Quality is unchanged.")
        #expect(Explain.strategy(.serverTranscode).title == "Server Transcode")
        #expect(Explain.strategy(.serverTranscode).body == "The server re-encodes the video or audio before sending it.")

        #expect(Explain.engineText(.mpv) == "mpv")
        #expect(Explain.engineText(.native) == "System player (AVPlayer)")
    }
}
