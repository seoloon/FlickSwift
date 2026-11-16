import FlickCore

/// Plain-language explanations of what the playback pipeline does (Playback
/// Info). The wording is deliberately literal: it never claims more than the
/// decision states. Port of `DESK/ui/src/features/player/explain.ts`, plus
/// `engineText` for the engine row (D4).
enum Explain {
    struct Strategy: Hashable, Sendable {
        var title: String
        var body: String
    }

    struct Summary: Hashable, Sendable {
        var strategy: Strategy
        var video: String
        var audio: String
    }

    /// `strategyText`.
    static func strategy(_ label: StrategyLabel) -> Strategy {
        switch label {
        case .directPlay:
            Strategy(title: L("Direct Play"), body: L("The original file is streamed untouched and played as-is."))
        case .directStream:
            Strategy(title: L("Direct Stream"), body: L("The server repackages the file without re-encoding. Quality is unchanged."))
        case .localDecode:
            Strategy(title: L("Local Decode"), body: L("The original file is streamed untouched; this device converts it for your screen or speakers."))
        case .serverTranscode:
            Strategy(title: L("Server Transcode"), body: L("The server re-encodes the video or audio before sending it."))
        }
    }

    static func videoText(_ plan: VideoOutputPlan) -> String {
        switch plan {
        case .sdr: "SDR"
        case .hdrPassthrough(let format): L("\(format) sent to the display")
        case .toneMapToSDR(let reason): L("HDR converted to SDR (\(reason))")
        case .dolbyVisionReshape(let output): L("Dolby Vision processed locally, output as \(output)")
        case .serverDetermined: L("Chosen by the server's transcoder")
        }
    }

    /// `formatNames`: trade names, never translated.
    static func formatName(_ format: BitstreamFormat) -> String {
        switch format {
        case .ac3: "Dolby Digital"
        case .eac3: "Dolby Digital+"
        case .dts: "DTS"
        case .dtsHD: "DTS-HD"
        case .trueHD: "Dolby TrueHD"
        }
    }

    static func audioText(_ plan: AudioOutputPlan) -> String {
        switch plan {
        case .bitstream(let format, let device, let reencoded):
            return reencoded ? L("Re-encoded to Dolby Digital for \(device)") : L("\(formatName(format)) passed through to \(device)")
        case .pcm(let sourceChannels, let outputChannels, let downmix, let spatialLost):
            let out = Format.channels(outputChannels)
            let src = Format.channels(sourceChannels)
            let base = downmix ? L("\(src) mixed down to \(out)") : L("\(src) decoded")
            return spatialLost ? L("\(base) (Atmos/DTS:X objects not reproduced)") : base
        case .serverDetermined:
            return L("Chosen by the server's transcoder")
        case .none:
            return L("No audio")
        }
    }

    static func summary(_ decision: PlaybackDecision) -> Summary {
        Summary(strategy: strategy(decision.label), video: videoText(decision.video), audio: audioText(decision.audio))
    }

    /// The engine playing the title, for Playback Info.
    static func engineText(_ engine: EngineKind) -> String {
        switch engine {
        case .mpv: "mpv"
        case .native: L("System player (AVPlayer)")
        }
    }
}
