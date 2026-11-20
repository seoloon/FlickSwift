import FlickCore

// Step 8 of `DecisionEngine.decide`: which engine plays the decision (Apple
// addition, D4 / D7). mpv by default; the system player (AVPlayer) when the
// file is eligible (D3, `NativeEligibility`) and it brings something; AirPlay
// always on the system player. Exactly one `engine-*` reason per decision.
// The delivery changes on one path only: an AirPlay file the receiver cannot
// open, for which the server is asked for HLS (`airplay-server-hls`).

enum EngineChoice {
    struct Step {
        var engine: EngineKind
        var delivery: DeliveryRequest
        var reasons: [DecisionReason]
    }

    /// Something the system player would bring over mpv.
    private struct Gain {
        var code: String
        /// Reason message when the system player is chosen for it.
        var message: String
        /// What is gained, opening the ineligible message ("Dolby Vision").
        var subject: String
        /// What mpv does instead ("reshaped, not sent as Dolby Vision").
        var consequence: String
    }

    /// Order: AirPlay (the receiver needs the system player), *Always mpv*,
    /// then the first gain, a request the user made (PiP) before the
    /// picture (Dolby Vision, then HDR) before the sound (Atmos).
    static func choose(_ input: DecisionInput, mpv decision: PlaybackDecision, display: DisplayCapabilities?, device: AudioDevice?) throws(Unplayable) -> Step {
        let context = input.engine
        var log = Log()

        if context.purpose == .airPlay {
            log.info(ReasonCode.engineNativeAirPlay, "AirPlay needs the system player")
            guard case .failure(let why) = NativeEligibility.check(source: input.offer.source, decision: decision) else {
                return Step(engine: .native, delivery: decision.delivery, reasons: log.reasons)
            }
            let (delivery, details) = try airPlayDelivery(input, decision: decision, reasons: log.reasons)
            log.degraded(ReasonCode.airPlayServerHLS, "\(why.message); the server sends an HLS stream for AirPlay (\(details))")
            return Step(engine: .native, delivery: delivery, reasons: log.reasons)
        }

        if context.choice == .alwaysMPV {
            log.info(ReasonCode.engineAlwaysMPV, "Always mpv is selected in settings")
            return Step(engine: .mpv, delivery: decision.delivery, reasons: log.reasons)
        }

        guard let gain = gains(input, decision: decision, display: display, device: device).first else {
            log.info(ReasonCode.engineMPV, "Played by mpv: the system player would bring nothing more for this file")
            return Step(engine: .mpv, delivery: decision.delivery, reasons: log.reasons)
        }
        switch NativeEligibility.check(source: input.offer.source, decision: decision) {
        case .success:
            log.info(gain.code, gain.message)
            return Step(engine: .native, delivery: decision.delivery, reasons: log.reasons)
        case .failure(let why):
            log.degraded(ReasonCode.engineNativeIneligible, "\(gain.subject) \(why.context): played by mpv (\(gain.consequence))")
            return Step(engine: .mpv, delivery: decision.delivery, reasons: log.reasons)
        }
    }

    /// D4. Picture gains need the video untouched by the server, the Atmos
    /// gain the audio untouched.
    private static func gains(_ input: DecisionInput, decision: PlaybackDecision, display: DisplayCapabilities?, device: AudioDevice?) -> [Gain] {
        let (source, mpv, settings) = (input.offer.source, input.engine.mpv, input.settings)
        var gains: [Gain] = []

        if input.engine.purpose == .pictureInPicture && !mpv.pictureInPicture {
            gains.append(Gain(
                code: ReasonCode.engineNativePiP,
                message: "Picture in Picture needs the system player (mpv cannot do it on this device)",
                subject: "Picture in Picture",
                consequence: "Picture in Picture is not available for this file"
            ))
        }

        if let v = decision.videoStream.flatMap({ i in source.video.first { $0.index == i } }),
           decision.video != .serverDetermined,
           DecisionEngine.showsHDR(display, settings: settings) {
            if case .dolbyVision = v.range, let display, display.dolbyVision == true {
                gains.append(Gain(
                    code: ReasonCode.engineNativeDV,
                    message: "Dolby Vision sent to \(display.name) by the system player",
                    subject: "Dolby Vision",
                    consequence: "reshaped, not sent as Dolby Vision"
                ))
            } else if v.range.isHDR && !mpv.hdrOutput {
                gains.append(Gain(
                    code: ReasonCode.engineNativeHDR,
                    message: "\(v.range.label) output in HDR by the system player (mpv cannot output HDR on this device)",
                    subject: v.range.label,
                    consequence: "tone-mapped to SDR"
                ))
            }
        }

        if let a = decision.audioStream.flatMap({ i in source.audio.first { $0.index == i } }),
           let route = nativeAtmosRoute(a, device: device, os: input.caps.system.os, settings: settings),
           decision.audio != .serverDetermined {
            let mpvKeepsAtmos: Bool
            if case .bitstream(.eac3, _, false) = decision.audio { mpvKeepsAtmos = true } else { mpvKeepsAtmos = false }
            if !mpvKeepsAtmos {
                gains.append(Gain(
                    code: ReasonCode.engineNativeAtmos,
                    message: "Dolby Atmos passed to \(route.name) by the system player",
                    subject: "Dolby Atmos",
                    consequence: "Atmos objects not reproduced"
                ))
            }
        }
        return gains
    }

    /// The iOS / tvOS route that takes E-AC3 JOC (Atmos) from the system
    /// player: one seen accepting multichannel audio, unless the user's
    /// channel setting caps the output below the source.
    static func nativeAtmosRoute(_ a: AudioStream, device: AudioDevice?, os: OSKind, settings: Settings) -> AudioDevice? {
        guard a.codec == .eac3, a.spatial == .dolbyAtmos, os == .iOS || os == .tvOS,
              let device, device.nativeMultichannel == true else { return nil }
        if let cap = settings.audio.channels.channels, cap < a.channels { return nil }
        return device
    }

    /// D7: the stream asked of the server when the receiver cannot open the
    /// file. Only the container: HLS remux, streams copied. Video other than
    /// H.264 / HEVC: H.264. Audio other than AAC / AC3 / E-AC3: AAC. A chosen
    /// subtitle is burned in, text included; the video is then re-encoded in
    /// its own codec, as for the bitrate cap. A transcode keeps its limits.
    private static func airPlayDelivery(_ input: DecisionInput, decision: PlaybackDecision, reasons: [DecisionReason]) throws(Unplayable) -> (DeliveryRequest, String) {
        let (source, policy, prefs) = (input.offer.source, input.offer.policy, input.settings.playback)
        let videoCodec = NativeEligibility.effectiveVideoCodec(source: source, decision: decision)
        let audioCodec = NativeEligibility.effectiveAudioCodec(source: source, decision: decision)
        let videoOK = videoCodec.map(NativeEligibility.videoCodecs.contains) ?? true
        let audioOK = audioCodec.map(NativeEligibility.audioCodecs.contains) ?? true
        let burn: Int? =
            switch decision.subtitles {
            case .local(let index, _), .burnIn(let index): index
            case .none: nil
            }

        func transcode(video: VideoCodec?, audio: AudioCodec?, maxBitrate: Int?, maxWidth: Int?, audioChannels: Int?) -> (DeliveryRequest, String) {
            var details = [
                video.map { "video re-encoded to \($0.label)" } ?? "video copied",
                audio.map { "audio re-encoded to \($0.label)" } ?? "audio copied",
            ]
            if burn != nil { details.append("subtitles burned in") }
            return (.transcode(video: video, audio: audio, maxBitrate: maxBitrate, maxWidth: maxWidth, audioChannels: audioChannels, burnSubtitle: burn), details.joined(separator: ", "))
        }

        // Already a server stream (HLS): keep its limits, fix what the receiver cannot open.
        if case let .transcode(v, a, rate, width, channels, _) = decision.delivery {
            let video = videoOK ? (v ?? (burn != nil ? videoCodec : nil)) : .h264
            return transcode(video: video, audio: audioOK ? a : .aac, maxBitrate: rate, maxWidth: width, audioChannels: channels)
        }
        if videoOK && audioOK && burn == nil && policy.directStreamAllowed && prefs.allowDirectStream {
            return (.remux(container: "hls"), "remuxed, nothing re-encoded")
        }
        guard policy.transcodeAllowed && prefs.allowTranscode else {
            var log = Log()
            log.blocking(
                ReasonCode.noDelivery,
                prefs.allowTranscode
                    ? "AirPlay needs a server stream (HLS), which the server does not allow for this user"
                    : "AirPlay needs a server stream (HLS), but transcoding is disabled in settings"
            )
            throw Unplayable(reasons: decision.reasons + reasons + log.reasons)
        }
        // Only the container, and the server refuses a remux (Direct Stream
        // off for this user or in settings): a server stream with nothing
        // re-encoded asked (`.transcode(nil, nil, …)`, streams copied into
        // HLS); a server that will not copy them re-encodes as it decides.
        let video = videoOK ? (burn != nil ? videoCodec : nil) : .h264
        return transcode(video: video, audio: audioOK ? nil : .aac, maxBitrate: nil, maxWidth: nil, audioChannels: nil)
    }
}
