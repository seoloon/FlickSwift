import Foundation
import FlickCore

// Playback decision engine. Port of `DESK/crates/playback/src/lib.rs`.
//
// `DecisionEngine.decide` is a pure function: same inputs, same decision. It
// never touches the OS, the network or mpv, which is what makes the Direct
// Play guarantees testable. Every branch records a `DecisionReason` so the
// player's Technical Details page can explain *why*.

/// The source cannot be played with the current settings/server policy.
public struct Unplayable: LocalizedError, Hashable, Sendable {
    public var reasons: [DecisionReason]

    public init(reasons: [DecisionReason]) {
        self.reasons = reasons
    }

    public var message: String {
        let blocking = reasons.filter { $0.severity == .blocking }.map(\.message)
        return "This title cannot be played with the current settings: \(blocking.joined(separator: "; "))."
    }

    public var errorDescription: String? { message }
}

public enum DecisionEngine {
    public static func decide(_ input: DecisionInput) throws(Unplayable) -> PlaybackDecision {
        let (offer, caps, settings) = (input.offer, input.caps, input.settings)
        let source = offer.source
        var log = Log()

        let video = source.primaryVideo
        let audio = TrackSelection.selectAudio(source, request: input.audio, languages: settings.playback.preferredAudioLanguages, original: input.originalLanguage)
        let subtitle = TrackSelection.selectSubtitle(source, request: input.subtitle, prefs: settings.subtitles, audio: audio)

        // --- 1. Local decodability -------------------------------------------
        let decode = video.map { assessVideo($0, caps: caps, settings: settings, log: &log) }
        let audioDecodable: Bool
        if let audio, case .other = audio.codec { audioDecodable = false } else { audioDecodable = true }
        if !audioDecodable {
            log.degraded(ReasonCode.audioCodecUnsupported, "Audio codec unknown to the local engine")
        }

        // --- 2. Delivery -----------------------------------------------------
        var transcodeVideo: VideoCodec?
        var transcodeAudio: AudioCodec?
        var maxBitrate: Int?
        var maxWidth: Int?

        if let v = video, let d = decode {
            if d == .unsupported {
                transcodeVideo = transcodeTarget(caps)
            } else if d == .software, let h = settings.playback.transcodeWithoutHwdecMinHeight, v.height >= h {
                log.info(ReasonCode.transcodeNoHwdecPolicy, "\(v.height)p \(v.codec.label) without GPU decoding: server transcode preferred by settings")
                transcodeVideo = transcodeTarget(caps)
            }
        }
        if !audioDecodable {
            transcodeAudio = .aac
        }
        if let limit = settings.playback.maxBitrate, let rate = source.bitrate, rate > limit {
            log.info(ReasonCode.bitrateLimit, "Source bitrate \(mbps(rate)) Mb/s exceeds the \(mbps(limit)) Mb/s limit")
            maxBitrate = limit
            maxWidth = maxWidthForBitrate(limit).flatMap { w in video.map { $0.width > w } == true ? w : nil }
            if let w = maxWidth {
                log.info(ReasonCode.bitrateLimit, "Picture scaled down to \(w) pixels wide to fit the limit")
            }
            if transcodeVideo == nil {
                transcodeVideo = video?.codec ?? .h264
            }
        }

        let needsTranscode = transcodeVideo != nil || transcodeAudio != nil || maxBitrate != nil
        let policy = offer.policy
        for r in policy.serverReasons {
            log.info(ReasonCode.serverReason, "Server: \(r)")
        }

        let delivery: DeliveryRequest
        if !needsTranscode && policy.directPlayAllowed {
            log.info(ReasonCode.directPlay, "Original file streamed untouched")
            delivery = .direct
        } else if !needsTranscode && policy.directStreamAllowed && settings.playback.allowDirectStream {
            log.info(ReasonCode.directStream, "Server refuses direct play; remuxing without re-encoding")
            delivery = .remux(container: "mkv")
        } else if policy.transcodeAllowed && settings.playback.allowTranscode {
            if !policy.directPlayAllowed && !needsTranscode {
                log.degraded(ReasonCode.serverForcedTranscode, "Server policy forces a transcode")
                transcodeVideo = video.map { _ in transcodeTarget(caps) }
            }
            delivery = .transcode(video: transcodeVideo, audio: transcodeAudio, maxBitrate: maxBitrate, maxWidth: maxWidth, audioChannels: nil, burnSubtitle: nil)
        } else {
            log.blocking(
                ReasonCode.noDelivery,
                settings.playback.allowTranscode
                    ? "The server does not allow direct play, remux or transcoding for this user"
                    : "Transcoding is disabled in settings and the media cannot be played directly"
            )
            throw Unplayable(reasons: log.reasons)
        }

        // --- 3. Local output paths --------------------------------------------
        let display = input.displayID.flatMap(caps.display) ?? caps.primaryDisplay
        let device = settings.audio.device.flatMap(caps.audio.device) ?? caps.audio.defaultOutput
        /// Output plans, burn-in and label for one delivery on one engine.
        /// Re-run by the engine step when it changes either, so plans,
        /// reasons and label always describe the final decision.
        func localOutputs(_ delivery: DeliveryRequest, _ engine: EngineKind) -> LocalOutputs {
            var log = Log()
            var delivery = delivery
            let transcodingVideo = delivery.transcodesVideo
            let transcodingAudio: Bool
            if case .transcode(_, .some, _, _, _, _) = delivery { transcodingAudio = true } else { transcodingAudio = false }

            let videoPlan: VideoOutputPlan =
                if let v = video {
                    transcodingVideo ? .serverDetermined : videoOutput(v, display: display, settings: settings, mpv: input.engine.mpv, engine: engine, log: &log)
                } else {
                    .sdr
                }
            let audioPlan: AudioOutputPlan =
                if let a = audio {
                    if transcodingAudio {
                        .serverDetermined
                    } else if engine == .native, input.engine.purpose != .airPlay,
                              let route = EngineChoice.nativeAtmosRoute(a, device: device, os: caps.system.os, settings: settings) {
                        // Not on AirPlay: this device's route is not the receiver's.
                        nativeAtmos(route, log: &log)
                    } else if engine == .native {
                        nativeAudio(a, device: device, settings: settings, ac3Encoder: input.engine.mpv.ac3Encoder, os: caps.system.os, log: &log)
                    } else {
                        audioOutput(a, device: device, settings: settings, ac3Encoder: input.engine.mpv.ac3Encoder, os: caps.system.os, log: &log)
                    }
                } else {
                    .none
                }
            let subtitlePlan = subtitlePlan(subtitle, delivery: delivery, log: &log)
            if case let .transcode(v, a, rate, width, channels, _) = delivery, case .burnIn(let index) = subtitlePlan {
                delivery = .transcode(video: v, audio: a, maxBitrate: rate, maxWidth: width, audioChannels: channels, burnSubtitle: index)
            }

            let label: StrategyLabel =
                switch delivery {
                case .transcode: .serverTranscode
                case .remux: .directStream
                case .direct: isLocalConversion(videoPlan, audioPlan) ? .localDecode : .directPlay
                }
            return LocalOutputs(delivery: delivery, video: videoPlan, audio: audioPlan, subtitles: subtitlePlan, label: label, reasons: log.reasons)
        }

        let hardwareDecode: Bool? =
            switch decode {
            case .hardware: true
            case .software: false
            default: nil
            }
        func decision(_ out: LocalOutputs, _ engine: EngineKind, _ engineReasons: [DecisionReason]) -> PlaybackDecision {
            // AirPlay: the receiver fetches and decodes the stream, so this
            // device's decoders say nothing about it (Task 5 minor, T18).
            let receiverDecodes = engine == .native && input.engine.purpose == .airPlay
            let localDecode: Set<String> = [ReasonCode.hwdec, ReasonCode.swdec, ReasonCode.hwdecDisabled, ReasonCode.hwdecUnknown]
            return PlaybackDecision(
                label: out.label,
                sourceID: source.id,
                delivery: out.delivery,
                videoStream: video?.index,
                audioStream: audio?.index,
                video: out.video,
                audio: out.audio,
                subtitles: out.subtitles,
                hardwareDecode: receiverDecodes ? nil : hardwareDecode,
                engine: engine,
                reasons: (receiverDecodes ? log.reasons.filter { !localDecode.contains($0.code) } : log.reasons) + out.reasons + engineReasons
            )
        }

        let mpvOutputs = localOutputs(delivery, .mpv)
        let mpvDecision = decision(mpvOutputs, .mpv, [])

        // --- 8. Engine choice (Apple addition) --------------------------------
        // Skipped in the desktop's context: engine `.mpv`, no engine reason.
        guard !input.engine.skipsEngineStep else { return mpvDecision }
        let step = try EngineChoice.choose(input, mpv: mpvDecision, display: display, device: device)
        let outputs = step.engine == .mpv && step.delivery == mpvOutputs.delivery ? mpvOutputs : localOutputs(step.delivery, step.engine)
        return decision(outputs, step.engine, step.reasons)
    }

    /// Step 3's result for one (delivery, engine).
    struct LocalOutputs {
        var delivery: DeliveryRequest
        var video: VideoOutputPlan
        var audio: AudioOutputPlan
        var subtitles: SubtitlePlan
        var label: StrategyLabel
        var reasons: [DecisionReason]
    }

    /// The display shows HDR for this title: OS HDR active, or (tvOS, D12)
    /// the TV switches itself to HDR with *Match frame rate and dynamic range*.
    static func showsHDR(_ display: DisplayCapabilities?, settings: Settings) -> Bool {
        guard settings.video.hdr == .auto, let display else { return false }
        return display.hdr.isActive || (display.switchesToHDR && settings.video.matchDisplay)
    }

    // MARK: - Steps

    private enum VideoDecode {
        case hardware
        case software
        /// Hardware support could not be determined.
        case unknown
        case unsupported
    }

    private static func mbps(_ bps: Int) -> String {
        String(format: "%.1f", Double(bps) / 1_000_000.0)
    }

    private static func isLocalConversion(_ video: VideoOutputPlan, _ audio: AudioOutputPlan) -> Bool {
        switch video {
        case .toneMapToSDR, .dolbyVisionReshape: return true
        default: break
        }
        switch audio {
        case .pcm(_, _, true, _), .pcm(_, _, _, true), .bitstream(_, _, true): return true
        default: return false
        }
    }

    private static func bitDepth(_ v: VideoStream) -> Int {
        v.bitDepth ?? (v.range.isHDR ? 10 : 8)
    }

    private static func assessVideo(_ v: VideoStream, caps: CapabilityReport, settings: Settings, log: inout Log) -> VideoDecode {
        let label = "\(v.codec.label) \(bitDepth(v))-bit"
        if case .other = v.codec {
            log.degraded(ReasonCode.videoCodecUnsupported, "Video codec \(v.codec.label) unknown to the local engine")
            return .unsupported
        }
        if settings.video.hardwareDecoding == .off {
            log.info(ReasonCode.hwdecDisabled, "Hardware decoding disabled in settings: CPU decoding")
            return .software
        }
        if !caps.video.hardwareProbeOK {
            log.info(ReasonCode.hwdecUnknown, "\(label): GPU decoder support unknown on this platform; mpv will try and fall back to CPU")
            return .unknown
        }
        if let d = caps.video.hwDecoder(v.codec, bitDepth: bitDepth(v)) {
            log.info(ReasonCode.hwdec, "\(label) decoded by the GPU (\(d.api), \(d.profile))")
            return .hardware
        }
        log.degraded(ReasonCode.swdec, "No GPU decoder for \(label): CPU decoding (higher power use, may drop frames at 4K)")
        return .software
    }

    /// Codec to request when the server must re-encode: the best one we can
    /// hardware-decode, falling back to universally supported H.264.
    private static func transcodeTarget(_ caps: CapabilityReport) -> VideoCodec {
        caps.video.hwDecoder(.hevc, bitDepth: 10) != nil ? .hevc : .h264
    }

    private static func videoOutput(_ v: VideoStream, display: DisplayCapabilities?, settings: Settings, mpv: MPVAbilities, engine: EngineKind, log: inout Log) -> VideoOutputPlan {
        guard v.range.isHDR else { return .sdr }
        let hdrState = display?.hdr
        let displayName = display?.name ?? "the display"
        let displayHDR = showsHDR(display, settings: settings)
        // D5: the display is reported as it is; mpv's own limit is applied
        // here. The system player outputs HDR wherever the display shows it.
        let passthrough = displayHDR && (engine == .native || mpv.hdrOutput)
        let how = hdrState?.isActive == true ? "OS HDR active" : "display switched to HDR for this title"

        func whySDR() -> String {
            if settings.video.hdr == .forceSDR {
                return "HDR disabled in settings"
            }
            if displayHDR {
                return "mpv cannot output HDR on this device"
            }
            switch hdrState {
            case .supportedButOff: return "\(displayName) supports HDR but HDR is off in the OS"
            case .unsupported: return "\(displayName) is not HDR capable"
            case .unknown(let reason): return "HDR state of \(displayName) unknown (\(reason))"
            case nil: return "no display information"
            case .active: return "mpv cannot output HDR on this device"
            }
        }

        if case let .dolbyVision(profile, compat, enhancementLayer) = v.range {
            if enhancementLayer {
                log.degraded(ReasonCode.dvFELIgnored, "Dolby Vision enhancement layer (profile 7 FEL) is not applied; base layer + RPU used")
            }
            // The system player signals Dolby Vision, only to a display seen doing it.
            if engine == .native && passthrough && display?.dolbyVision == true {
                log.info(ReasonCode.hdrPassthrough, "Dolby Vision signalled to \(displayName) (\(how))")
                return .hdrPassthrough(format: "Dolby Vision")
            }
            let output = passthrough ? "HDR10 (PQ)" : "SDR"
            if engine == .native {
                log.degraded(ReasonCode.dvReshape, "Dolby Vision: mapped by the system player; output as \(output). The display does not receive a Dolby Vision signal")
            } else {
                let profileText = profile.map { " profile \($0)" } ?? ""
                let detail =
                    switch compat {
                    case .none: "RPU reshaping is required (no fallback layer)"
                    case .hdr10: "HDR10 base layer with Dolby Vision metadata"
                    case .sdr: "SDR base layer with Dolby Vision metadata"
                    case .hlg: "HLG base layer with Dolby Vision metadata"
                    }
                log.degraded(
                    ReasonCode.dvReshape,
                    "Dolby Vision\(profileText): \(detail); output as \(output). The display does not receive a Dolby Vision signal"
                )
            }
            if !passthrough {
                log.info(ReasonCode.hdrTonemap, whySDR())
            }
            return .dolbyVisionReshape(output: output)
        }

        if passthrough {
            log.info(ReasonCode.hdrPassthrough, "\(v.range.label) signalled to \(displayName) (\(how))")
            return .hdrPassthrough(format: v.range.label)
        }
        let reason = whySDR()
        log.degraded(ReasonCode.hdrTonemap, "\(v.range.label) tone-mapped to SDR: \(reason)")
        return .toneMapToSDR(reason: reason)
    }

    /// The system player's audio outside the Atmos route: mpv's plan, except
    /// that the system player does not bitstream (D14) and, on AirPlay, the
    /// local receiver is not the output. A bitstream plan is recomputed as
    /// if passthrough were off, and said once.
    private static func nativeAudio(_ a: AudioStream, device: AudioDevice?, settings: Settings, ac3Encoder: Bool, os: OSKind, log: inout Log) -> AudioOutputPlan {
        var attempt = Log()
        let plan = audioOutput(a, device: device, settings: settings, ac3Encoder: ac3Encoder, os: os, log: &attempt)
        guard case .bitstream = plan else {
            log.reasons += attempt.reasons
            return plan
        }
        var noPassthrough = settings
        noPassthrough.audio.passthrough = false
        noPassthrough.audio.ac3Reencode = false
        var pcm = Log()
        let decoded = audioOutput(a, device: device, settings: noPassthrough, ac3Encoder: ac3Encoder, os: os, log: &pcm)
        // "needs passthrough, which is disabled" would blame a setting the user left on.
        log.reasons += pcm.reasons.filter { $0.code != ReasonCode.spatialNeedsBitstream }
        log.info(ReasonCode.nativeAudioSystem, "The system player handles the audio output; passthrough settings apply to mpv only.")
        return decoded
    }

    /// E-AC3 JOC on the system player, to a multichannel route: Atmos kept.
    private static func nativeAtmos(_ route: AudioDevice, log: inout Log) -> AudioOutputPlan {
        log.info(ReasonCode.bitstream, "Dolby Digital Plus (Atmos) passed to \(route.name) by the system player")
        return .bitstream(format: .eac3, device: route.name, reencoded: false)
    }

    /// `ac3Encoder`: mpv's FFmpeg can re-encode to AC3. Without it the
    /// re-encode is not planned, as if `ac3Reencode` were off.
    private static func audioOutput(_ a: AudioStream, device: AudioDevice?, settings: Settings, ac3Encoder: Bool, os: OSKind, log: inout Log) -> AudioOutputPlan {
        let prefs = settings.audio
        guard let device else {
            log.degraded(ReasonCode.audioDeviceUnknown, "No audio device information: decoding to PCM with OS defaults")
            return .pcm(sourceChannels: a.channels, outputChannels: min(a.channels, 2), downmix: a.channels > 2, spatialLost: a.spatial != nil)
        }

        if let format = a.codec.bitstreamFormat {
            if prefs.passthrough {
                func allowed(_ f: BitstreamFormat) -> Bool { prefs.passthroughFormats.contains(f) && device.passthrough.supports(f) }
                if allowed(format) {
                    log.info(ReasonCode.bitstream, "\(a.codec.label) bitstreamed to \(device.name)")
                    return .bitstream(format: format, device: device.name, reencoded: false)
                }
                if format == .dtsHD && allowed(.dts) {
                    log.degraded(ReasonCode.bitstreamDTSCore, "\(device.name) does not accept DTS-HD: bitstreaming the lossy DTS core")
                    return .bitstream(format: .dts, device: device.name, reencoded: false)
                }
                let why =
                    !prefs.passthroughFormats.contains(format)
                    ? "\(a.codec.label) passthrough is disabled in settings"
                    : "\(device.name) rejected \(a.codec.label) passthrough during the device probe"
                log.degraded(ReasonCode.bitstreamUnavailable, "\(why): decoding to PCM")
            } else if a.spatial != nil {
                log.degraded(ReasonCode.spatialNeedsBitstream, "Object audio (Atmos/DTS:X) needs passthrough, which is disabled")
            }
        }

        if prefs.ac3Reencode && ac3Encoder && a.channels > 2 && device.passthrough.supports(.ac3) {
            log.degraded(ReasonCode.ac3Reencode, "\(a.codec.label) decoded and re-encoded to Dolby Digital 5.1 for \(device.name) (lossy)")
            return .bitstream(format: .ac3, device: device.name, reencoded: true)
        }

        let outputChannels = pcmOutputChannels(source: a.channels, device: device.channels, override: prefs.channels.channels, os: os)
        let downmix = a.channels > outputChannels
        let spatialLost = a.spatial != nil
        if downmix {
            log.degraded(ReasonCode.downmix, "\(a.channelsLabel) downmixed to \(outputChannels) channels for \(device.name)")
        } else {
            log.info(ReasonCode.pcm, "\(a.channelsLabel) decoded to \(a.channels) PCM channels")
        }
        if spatialLost {
            log.degraded(ReasonCode.spatialLost, "Atmos/DTS:X objects are not reproduced; the channel bed is played")
        }
        return .pcm(sourceChannels: a.channels, outputChannels: outputChannels, downmix: downmix, spatialLost: spatialLost)
    }

    /// The channel count of the PCM sent to the output. A user override wins.
    /// On iOS and tvOS the route's count is a ceiling, not a target: an Apple
    /// TV on an 8-channel HDMI route must send a stereo file as stereo, so the
    /// receiver can upmix it itself, not as 7.1 with six silent channels. The
    /// Mac mirrors the desktop: the shared-mode mixer runs at the device's
    /// channel count.
    static func pcmOutputChannels(source: Int, device: Int, override: Int?, os: OSKind) -> Int {
        if let override { return max(override, 1) }
        switch os {
        case .iOS, .tvOS: return max(min(source, device), 1)
        case .macOS, .other: return max(device, 1)
        }
    }

    private static func subtitlePlan(_ subtitle: SubtitleStream?, delivery: DeliveryRequest, log: inout Log) -> SubtitlePlan {
        guard let s = subtitle else { return .none }
        let transcodingVideo = delivery.transcodesVideo
        if transcodingVideo && s.format.isBitmap && !s.external {
            log.degraded(ReasonCode.subtitleBurnIn, "Bitmap subtitle embedded in a transcoded stream: the server must burn it into the video")
            return .burnIn(index: s.index)
        }
        if case .transcode(_, _, _, _, _, .some(let burned)) = delivery, burned == s.index {
            // AirPlay (D7): the server burns the chosen subtitle, text included.
            log.degraded(ReasonCode.subtitleBurnIn, "Subtitles burned into the video by the server")
            return .burnIn(index: s.index)
        }
        let external = s.external || transcodingVideo
        log.info(ReasonCode.subtitleLocal, "Subtitles rendered locally over the video")
        return .local(index: s.index, external: external)
    }
}

struct Log {
    var reasons: [DecisionReason] = []

    mutating func info(_ code: String, _ message: String) {
        reasons.append(DecisionReason(code: code, severity: .info, message: message))
    }

    mutating func degraded(_ code: String, _ message: String) {
        reasons.append(DecisionReason(code: code, severity: .degraded, message: message))
    }

    mutating func blocking(_ code: String, _ message: String) {
        reasons.append(DecisionReason(code: code, severity: .blocking, message: message))
    }
}

private extension DeliveryRequest {
    var transcodesVideo: Bool {
        if case .transcode(.some, _, _, _, _, _) = self { true } else { false }
    }
}
