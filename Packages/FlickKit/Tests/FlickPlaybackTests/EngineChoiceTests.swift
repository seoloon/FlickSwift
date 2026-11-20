import Foundation
import Testing
import FlickCore
@testable import FlickPlayback

// Engine choice step (Apple addition, D3 / D4 / D7 / D12): mpv by default,
// AVPlayer when the file is eligible and it brings something, AirPlay always
// on AVPlayer, the only path where the step changes the delivery.

// MARK: - Fixtures

/// The two outcomes of the spike, independent of `MPVAbilities.current(_:)`.
private let mpvWithHDR = MPVAbilities(hdrOutput: true, pictureInPicture: false, colorspaceHintAtRuntime: true)
private let mpvWithoutHDR = MPVAbilities(hdrOutput: false, pictureInPicture: false, colorspaceHintAtRuntime: false)

private func context(_ choice: PlayerEngineChoice = .automatic, _ mpv: MPVAbilities = mpvWithoutHDR, _ purpose: PlaybackPurpose = .local) -> EngineContext {
    EngineContext(choice: choice, mpv: mpv, purpose: purpose)
}

private func inContainer(_ container: String, _ o: SourceOffer) -> SourceOffer {
    var o = o
    o.source.container = container
    return o
}

private func mp4(_ video: VideoStream, _ audio: [AudioStream], _ subtitles: [SubtitleStream] = []) -> SourceOffer {
    inContainer("mp4", offer(video, audio, subtitles))
}

private func mkv(_ video: VideoStream, _ audio: [AudioStream], _ subtitles: [SubtitleStream] = []) -> SourceOffer {
    offer(video, audio, subtitles)
}

/// `caps` with the primary display changed.
private func caps(_ hdr: HDRState, _ devices: [AudioDevice], os: OSKind = .macOS, dolbyVision: Bool?, switchesToHDR: Bool = false) -> CapabilityReport {
    var c = caps(hdr, devices)
    c.system.os = os
    c.displays[0].dolbyVision = dolbyVision
    c.displays[0].switchesToHDR = switchesToHDR
    return c
}

private func decide(_ o: SourceOffer, _ c: CapabilityReport, _ s: Settings, subtitle: TrackRequest = .auto, _ engine: EngineContext) throws -> PlaybackDecision {
    try DecisionEngine.decide(input(o, c, s, subtitle: subtitle, engine: engine))
}

private func decide(_ o: SourceOffer, _ c: CapabilityReport, subtitle: TrackRequest = .auto, _ engine: EngineContext) throws -> PlaybackDecision {
    try decide(o, c, Settings(), subtitle: subtitle, engine)
}

private func engineReasons(_ d: PlaybackDecision) -> [DecisionReason] {
    d.reasons.filter { $0.code.hasPrefix("engine-") }
}

private func reason(_ d: PlaybackDecision, _ code: String) -> DecisionReason? {
    d.reasons.first { $0.code == code }
}

private let dv81 = DynamicRange.dolbyVision(profile: 8, compat: .hdr10, enhancementLayer: false)
private let spk = device("spk", 2, [])
private let atmosTV = AudioDevice(id: "tv", name: "Living Room TV", connection: .hdmi, channels: 8, passthrough: .notSupportedByPlatform(reason: "no bitstream API"), nativeMultichannel: true)

// MARK: - Engine choice

@Test func alwaysMPVNeverPicksTheNativePlayerForLocalPlayback() throws {
    let c = caps(hdrOn(), [spk], dolbyVision: true)
    let o = mp4(video(.hevc, 3840, 2160, 10, dv81), [audio(1, .eac3, 6, "en", .dolbyAtmos)])
    for purpose in [PlaybackPurpose.local, .pictureInPicture] {
        let d = try decide(o, c, context(.alwaysMPV, mpvWithoutHDR, purpose))
        #expect(d.engine == .mpv)
        #expect(engineReasons(d).map(\.code) == [ReasonCode.engineAlwaysMPV])
        #expect(d.video == .dolbyVisionReshape(output: "SDR"))
        #expect(d.delivery == .direct)
    }
}

@Test func plainH264MP4StaysOnMPVWhenNothingIsGained() throws {
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "en", nil)])
    for hdr in [HDRState.unsupported, hdrOn()] {
        let d = try decide(o, caps(hdr, [spk], dolbyVision: true), context())
        #expect(d.engine == .mpv)
        #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineMPV, severity: .info, message: "Played by mpv: the system player would bring nothing more for this file")])
        #expect(d.label == .directPlay)
    }
}

@Test func dolbyVisionMP4OnADolbyVisionDisplayGoesNative() throws {
    let o = mp4(video(.hevc, 3840, 2160, 10, dv81), [aac])
    let d = try decide(o, caps(hdrOn(), [spk], dolbyVision: true), context(.automatic, mpvWithHDR))
    #expect(d.engine == .native)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeDV, severity: .info, message: "Dolby Vision sent to Test TV by the system player")])
    #expect(d.video == .hdrPassthrough(format: "Dolby Vision"))
    #expect(!has(d, ReasonCode.dvReshape))
    #expect(reason(d, ReasonCode.hdrPassthrough)?.message == "Dolby Vision signalled to Test TV (OS HDR active)")
    #expect(d.label == .directPlay)
    #expect(d.delivery == .direct)

    // Never promise Dolby Vision on a display that was not seen doing it.
    let unknown = try decide(o, caps(hdrOn(), [spk], dolbyVision: nil), context(.automatic, mpvWithHDR))
    #expect(unknown.engine == .mpv)
    #expect(engineReasons(unknown).map(\.code) == [ReasonCode.engineMPV])
    #expect(unknown.video == .dolbyVisionReshape(output: "HDR10 (PQ)"))
}

@Test func dolbyVisionMKVStaysOnMPVAndSaysWhy() throws {
    let o = mkv(video(.hevc, 3840, 2160, 10, dv81), [audio(1, .eac3, 6, "en", nil)])
    let d = try decide(o, caps(hdrOn(), [spk], dolbyVision: true), context(.automatic, mpvWithHDR))
    #expect(d.engine == .mpv)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeIneligible, severity: .degraded, message: "Dolby Vision in MKV: played by mpv (reshaped, not sent as Dolby Vision)")])
    #expect(d.video == .dolbyVisionReshape(output: "HDR10 (PQ)"))
    #expect(d.delivery == .direct)
}

@Test(arguments: [mpvWithHDR, mpvWithoutHDR])
func hdr10MP4GoesNativeOnlyWhenMPVCannotOutputHDR(mpv: MPVAbilities) throws {
    let o = mp4(video(.hevc, 3840, 2160, 10, .hdr10), [audio(1, .aac, 2, "en", nil)])
    let d = try decide(o, caps(hdrOn(), [spk], dolbyVision: false), context(.automatic, mpv))
    // Either way the HDR10 picture reaches the display untouched.
    #expect(d.video == .hdrPassthrough(format: "HDR10"))
    #expect(has(d, ReasonCode.hdrPassthrough))
    #expect(!has(d, ReasonCode.hdrTonemap))
    #expect(d.label == .directPlay)
    #expect(d.delivery == .direct)
    if mpv.hdrOutput {
        #expect(d.engine == .mpv)
        #expect(engineReasons(d).map(\.code) == [ReasonCode.engineMPV])
    } else {
        #expect(d.engine == .native)
        #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeHDR, severity: .info, message: "HDR10 output in HDR by the system player (mpv cannot output HDR on this device)")])
    }
}

@Test func eac3AtmosGoesNativeOnAMultichannelRoute() throws {
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .eac3, 6, "en", .dolbyAtmos)])
    let d = try decide(o, caps(.unsupported, [atmosTV], os: .tvOS, dolbyVision: nil), context())
    #expect(d.engine == .native)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeAtmos, severity: .info, message: "Dolby Atmos passed to Living Room TV by the system player")])
    #expect(d.audio == .bitstream(format: .eac3, device: "Living Room TV", reencoded: false))
    #expect(!has(d, ReasonCode.spatialLost))
    #expect(d.label == .directPlay)

    // A route that does not take multichannel audio, or a Mac: nothing gained.
    var stereo = atmosTV
    stereo.nativeMultichannel = false
    for c in [caps(.unsupported, [stereo], os: .tvOS, dolbyVision: nil), caps(.unsupported, [atmosTV], os: .macOS, dolbyVision: nil)] {
        let m = try decide(o, c, context())
        #expect(m.engine == .mpv)
        #expect(engineReasons(m).map(\.code) == [ReasonCode.engineMPV])
        guard case .pcm(_, _, _, true) = m.audio else { Issue.record("expected PCM without the Atmos objects, got \(m.audio)"); return }
    }

    // The user asked for stereo: the channel setting wins, nothing gained.
    var stereoSetting = Settings()
    stereoSetting.audio.channels = .stereo
    let capped = try decide(o, caps(.unsupported, [atmosTV], os: .tvOS, dolbyVision: nil), stereoSetting, context())
    #expect(capped.engine == .mpv)
    #expect(engineReasons(capped).map(\.code) == [ReasonCode.engineMPV])
    #expect(capped.audio == .pcm(sourceChannels: 6, outputChannels: 2, downmix: true, spatialLost: true))
    #expect(has(capped, ReasonCode.downmix))
    #expect(!has(capped, ReasonCode.bitstream))
}

@Test func nativePlayerLeavesPassthroughToMPV() throws {
    // A Mac whose receiver takes AC3, passthrough on: mpv bitstreams it.
    let c = caps(hdrOn(), [device("avr", 8, BitstreamFormat.all)], dolbyVision: false)
    let ac3 = audio(1, .ac3, 6, "en", nil)
    let pcm = AudioOutputPlan.pcm(sourceChannels: 6, outputChannels: 8, downmix: false, spatialLost: false)
    let system = DecisionReason(code: ReasonCode.nativeAudioSystem, severity: .info, message: "The system player handles the audio output; passthrough settings apply to mpv only.")

    let airPlay = try decide(mp4(video(.h264, 1920, 1080, 8, .sdr), [ac3]), c, passthroughOn(), context(.automatic, mpvWithHDR, .airPlay))
    let hdr = try decide(mp4(video(.hevc, 3840, 2160, 10, .hdr10), [ac3]), c, passthroughOn(), context(.automatic, mpvWithoutHDR))
    #expect(engineReasons(hdr).map(\.code) == [ReasonCode.engineNativeHDR])
    for d in [airPlay, hdr] {
        #expect(d.engine == .native)
        #expect(d.audio == pcm)
        #expect(d.reasons.filter { $0.code == ReasonCode.nativeAudioSystem } == [system])
        #expect(!has(d, ReasonCode.bitstream))
    }

    // The mpv path is unchanged.
    let mpv = try decide(mp4(video(.hevc, 3840, 2160, 10, .hdr10), [ac3]), c, passthroughOn(), context(.alwaysMPV, mpvWithoutHDR))
    #expect(mpv.engine == .mpv)
    #expect(mpv.audio == .bitstream(format: .ac3, device: "avr", reencoded: false))
    #expect(has(mpv, ReasonCode.bitstream))
    #expect(!has(mpv, ReasonCode.nativeAudioSystem))
}

struct IneligibleCase: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var offer: SourceOffer
    var subtitle: TrackRequest = .auto
    var purpose: PlaybackPurpose = .local
    /// `NativeIneligible.message`.
    var why: String
    /// Message of the `engine-native-ineligible` reason.
    var reason: String
}

private let hdrPicture = video(.hevc, 3840, 2160, 10, .hdr10)
private let aac = audio(1, .aac, 2, "en", nil)
private let tonemapped = "played by mpv (tone-mapped to SDR)"

@Test(arguments: [
    IneligibleCase(testDescription: "DTS in an MP4", offer: mp4(hdrPicture, [audio(1, .dts, 6, "en", nil)]),
                   why: "DTS audio is not supported by the system player", reason: "HDR10 with DTS audio: \(tonemapped)"),
    IneligibleCase(testDescription: "VC-1", offer: mp4(video(.vc1, 1920, 1080, 8, .sdr), [aac]), purpose: .pictureInPicture,
                   why: "VC-1 video is not supported by the system player",
                   reason: "Picture in Picture with VC-1 video: played by mpv (Picture in Picture is not available for this file)"),
    IneligibleCase(testDescription: "PGS chosen", offer: mp4(hdrPicture, [aac], [subtitle(3, .pgs, "fr", false)]), subtitle: .index(3),
                   why: "PGS subtitles are not supported by the system player", reason: "HDR10 with PGS subtitles: \(tonemapped)"),
    IneligibleCase(testDescription: "ASS chosen", offer: mp4(hdrPicture, [aac], [subtitle(3, .ass, "fr", false)]), subtitle: .index(3),
                   why: "ASS subtitles are not supported by the system player", reason: "HDR10 with ASS subtitles: \(tonemapped)"),
    IneligibleCase(testDescription: "external SRT chosen", offer: mp4(hdrPicture, [aac], [SubtitleStream(index: 3, format: .srt, language: "fr", external: true)]), subtitle: .index(3),
                   why: "External SRT subtitles are not supported by the system player", reason: "HDR10 with external SRT subtitles: \(tonemapped)"),
])
func avPlayerIneligibleFilesStayOnMPVAndSayWhy(_ t: IneligibleCase) throws {
    let d = try decide(t.offer, caps(hdrOn(), [spk], dolbyVision: false), subtitle: t.subtitle, context(.automatic, mpvWithoutHDR, t.purpose))
    #expect(d.engine == .mpv)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeIneligible, severity: .degraded, message: t.reason)])
    #expect(d.delivery == .direct)
    guard case .failure(let why) = NativeEligibility.check(source: t.offer.source, decision: d) else { Issue.record("expected an ineligible file"); return }
    #expect(why.message == t.why)
}

@Test func textSubtitlesOfAServerStreamAreIneligible() throws {
    // D3: a chosen text subtitle is eligible only inside an MP4 played as is.
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [aac], [subtitle(3, .other, "fr", false)])
    let d = try decide(o, caps(.unsupported, [spk], dolbyVision: nil), subtitle: .index(3), context())
    #expect(d.subtitles == .local(index: 3, external: false))
    guard case .success = NativeEligibility.check(source: o.source, decision: d) else { Issue.record("text embedded in an MP4 is eligible"); return }
    var remuxed = d
    remuxed.delivery = .remux(container: "hls")
    guard case .failure(let why) = NativeEligibility.check(source: o.source, decision: remuxed) else { Issue.record("expected an ineligible stream"); return }
    #expect(why.message == "Text subtitles of a server stream are not supported by the system player")

    // An embedded SRT in a transcode is side-loaded by the player, but it is
    // not an external file: the wording follows the stream.
    var capped = Settings()
    capped.playback.maxBitrate = 1_000_000
    let srt = mp4(video(.h264, 1920, 1080, 8, .sdr), [aac], [subtitle(3, .srt, "fr", false)])
    let t = try decide(srt, caps(.unsupported, [spk], dolbyVision: nil), capped, subtitle: .index(3), context())
    #expect(t.subtitles == .local(index: 3, external: true))
    guard case .failure(let transcoded) = NativeEligibility.check(source: srt.source, decision: t) else { Issue.record("expected an ineligible stream"); return }
    #expect(transcoded.message == "SRT subtitles of a server stream are not supported by the system player")
}

@Test func pipRequestGoesNativeOnlyWhenMPVCannotPiP() throws {
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [aac])
    let c = caps(.unsupported, [spk], dolbyVision: nil)
    let native = try decide(o, c, context(.automatic, mpvWithoutHDR, .pictureInPicture))
    #expect(native.engine == .native)
    #expect(engineReasons(native) == [DecisionReason(code: ReasonCode.engineNativePiP, severity: .info, message: "Picture in Picture needs the system player (mpv cannot do it on this device)")])

    var pip = mpvWithoutHDR
    pip.pictureInPicture = true
    let m = try decide(o, c, context(.automatic, pip, .pictureInPicture))
    #expect(m.engine == .mpv)
    #expect(engineReasons(m).map(\.code) == [ReasonCode.engineMPV])
}

@Test func pipRequestOnAnIneligibleFileKeepsMPVAndNeverTranscodes() throws {
    let o = mkv(video(.h264, 1920, 1080, 8, .sdr), [aac])
    let c = caps(.unsupported, [spk], dolbyVision: nil)
    let d = try decide(o, c, context(.automatic, mpvWithoutHDR, .pictureInPicture))
    #expect(d.engine == .mpv)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeIneligible, severity: .degraded, message: "Picture in Picture in MKV: played by mpv (Picture in Picture is not available for this file)")])
    #expect(d.delivery == .direct)
    #expect(d.label == .directPlay)
    #expect(d.delivery == (try decide(o, c, .desktopParity)).delivery)
}

// MARK: - AirPlay

@Test func airPlayRouteForcesNativeEvenWithAlwaysMPV() throws {
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [aac])
    let d = try decide(o, caps(.unsupported, [spk], dolbyVision: nil), context(.alwaysMPV, mpvWithHDR, .airPlay))
    #expect(d.engine == .native)
    #expect(engineReasons(d) == [DecisionReason(code: ReasonCode.engineNativeAirPlay, severity: .info, message: "AirPlay needs the system player")])
    #expect(!has(d, ReasonCode.airPlayServerHLS))
    #expect(d.delivery == .direct)
}

@Test func airPlayIneligibleFileAsksTheServerForHLSAndSaysSo() throws {
    let c = caps(.unsupported, [spk], dolbyVision: nil)
    let airPlay = context(.automatic, mpvWithoutHDR, .airPlay)

    // Only the container: remuxed to HLS, nothing re-encoded.
    let remux = try decide(mkv(video(.h264, 1920, 1080, 8, .sdr), [aac]), c, airPlay)
    #expect(remux.engine == .native)
    #expect(remux.delivery == .remux(container: "hls"))
    #expect(reason(remux, ReasonCode.airPlayServerHLS) == DecisionReason(code: ReasonCode.airPlayServerHLS, severity: .degraded, message: "MKV container is not supported by the system player; the server sends an HLS stream for AirPlay (remuxed, nothing re-encoded)"))
    #expect(engineReasons(remux).map(\.code) == [ReasonCode.engineNativeAirPlay])
    #expect(remux.label == .directStream)

    // A video codec the receiver cannot open: H.264.
    let vc1 = try decide(mkv(video(.vc1, 1920, 1080, 8, .sdr), [aac]), c, airPlay)
    #expect(vc1.delivery == .transcode(video: .h264, audio: nil, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: nil))
    #expect(reason(vc1, ReasonCode.airPlayServerHLS)?.message == "MKV container is not supported by the system player; the server sends an HLS stream for AirPlay (video re-encoded to H.264, audio copied)")
    #expect(vc1.video == .serverDetermined)
    #expect(vc1.label == .serverTranscode)

    // An audio codec the receiver cannot open: AAC.
    let dts = try decide(mp4(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .dts, 6, "en", nil)]), c, airPlay)
    #expect(dts.delivery == .transcode(video: nil, audio: .aac, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: nil))
    #expect(reason(dts, ReasonCode.airPlayServerHLS)?.message == "DTS audio is not supported by the system player; the server sends an HLS stream for AirPlay (video copied, audio re-encoded to AAC)")
    #expect(dts.audio == .serverDetermined)

    // The server stream AirPlay needs is not allowed: unplayable, and said.
    var noTranscode = Settings()
    noTranscode.playback.allowTranscode = false
    let err = try #require(#expect(throws: Unplayable.self) { try decide(mkv(video(.vc1, 1920, 1080, 8, .sdr), [aac]), c, noTranscode, airPlay) })
    #expect(err.reasons.contains { $0.code == ReasonCode.noDelivery && $0.severity == .blocking && $0.message == "AirPlay needs a server stream (HLS), but transcoding is disabled in settings" })
}

@Test func airPlayBurnsTheChosenSubtitle() throws {
    let c = caps(.unsupported, [spk], dolbyVision: nil)
    let airPlay = context(.automatic, mpvWithoutHDR, .airPlay)

    // Text included: the receiver only shows what it is sent.
    let srt = try decide(mkv(video(.h264, 1920, 1080, 8, .sdr), [aac], [subtitle(3, .srt, "fr", false)]), c, subtitle: .index(3), airPlay)
    #expect(srt.delivery == .transcode(video: .h264, audio: nil, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: 3))
    #expect(srt.subtitles == .burnIn(index: 3))
    #expect(reason(srt, ReasonCode.airPlayServerHLS)?.message == "MKV container is not supported by the system player; the server sends an HLS stream for AirPlay (video re-encoded to H.264, audio copied, subtitles burned in)")
    #expect(!has(srt, ReasonCode.subtitleLocal))

    // A bitmap subtitle in an otherwise eligible MP4: re-encoded in its own codec.
    let pgs = try decide(mp4(video(.hevc, 1920, 1080, 10, .sdr), [aac], [subtitle(3, .pgs, "fr", false)]), c, subtitle: .index(3), airPlay)
    #expect(pgs.delivery == .transcode(video: .hevc, audio: nil, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: 3))

    // Already a server transcode (bitrate cap): its limits are kept.
    var capped = Settings()
    capped.playback.maxBitrate = 20_000_000
    let t = try decide(mkv(video(.hevc, 3840, 2160, 10, .sdr), [aac], [subtitle(3, .srt, "fr", false)]), c, capped, subtitle: .index(3), airPlay)
    #expect(t.delivery == .transcode(video: .hevc, audio: nil, maxBitrate: 20_000_000, maxWidth: 1920, audioChannels: nil, burnSubtitle: 3))

    // Text inside an eligible MP4: delivered as is.
    let movText = try decide(mp4(video(.h264, 1920, 1080, 8, .sdr), [aac], [subtitle(3, .other, "fr", false)]), c, subtitle: .index(3), airPlay)
    #expect(movText.delivery == .direct)
    #expect(movText.subtitles == .local(index: 3, external: false))
}

/// Task 5 minors (T18): the receiver fetches and decodes the stream, so
/// this device's decoders and its multichannel route say nothing about it.
@Test func airPlayLeavesThisDevicesDecodersAndAtmosRouteOut() throws {
    let o = mp4(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .eac3, 6, "en", .dolbyAtmos)])
    let c = caps(.unsupported, [atmosTV], os: .iOS, dolbyVision: nil)

    let here = try decide(o, c, context())
    #expect(engineReasons(here).map(\.code) == [ReasonCode.engineNativeAtmos])
    #expect(here.hardwareDecode == true)
    #expect(has(here, ReasonCode.hwdec))

    let airPlay = try decide(o, c, context(.automatic, mpvWithoutHDR, .airPlay))
    #expect(airPlay.engine == .native)
    #expect(engineReasons(airPlay).map(\.code) == [ReasonCode.engineNativeAirPlay])
    #expect(airPlay.hardwareDecode == nil)
    #expect(!has(airPlay, ReasonCode.hwdec))
    #expect(!airPlay.reasons.contains { $0.message.contains("Living Room TV") }, "\(airPlay.reasons)")
    if case .bitstream = airPlay.audio { Issue.record("Atmos to this device's route on AirPlay: \(airPlay.audio)") }

    // CPU decoding here is not the receiver's either.
    var noGPU = c
    noGPU.video.hardwareDecoders = []
    let software = try decide(o, noGPU, context(.automatic, mpvWithoutHDR, .airPlay))
    #expect(!has(software, ReasonCode.swdec))
}

/// Task 5 minor (T18): only the container fails and the server refuses a
/// remux: a server stream with nothing re-encoded is asked.
@Test func airPlayContainerOnlyWithRemuxRefusedAsksACopyingServerStream() throws {
    let c = caps(.unsupported, [spk], dolbyVision: nil)
    var noRemux = Settings()
    noRemux.playback.allowDirectStream = false
    let d = try decide(mkv(video(.h264, 1920, 1080, 8, .sdr), [aac]), c, noRemux, context(.automatic, mpvWithoutHDR, .airPlay))
    #expect(d.delivery == .transcode(video: nil, audio: nil, maxBitrate: nil, maxWidth: nil, audioChannels: nil, burnSubtitle: nil))
    #expect(reason(d, ReasonCode.airPlayServerHLS)?.message == "MKV container is not supported by the system player; the server sends an HLS stream for AirPlay (video copied, audio copied)")
    #expect(d.label == .serverTranscode)
}

// MARK: - Cross-scenario guarantee

/// Every decision of `DecideTests` (the 27 desktop scenarios and the two
/// Apple additions), with the desktop's engine context.
private func desktopScenarios() -> [DecisionInput] {
    func s(_ edit: (inout Settings) -> Void) -> Settings {
        var s = Settings()
        edit(&s)
        return s
    }
    let spk2 = caps(.unsupported, [device("spk", 2, [])])
    let spdif = caps(.unsupported, [device("spdif", 2, [.ac3, .dts])])
    let sdr = video(.h264, 1920, 1080, 8, .sdr)
    let uhd = video(.hevc, 3840, 2160, 10, .hdr10)
    let prores = video(.other("prores"), 1920, 1080, 10, .sdr)
    let vp9 = video(.vp9, 3840, 2160, 10, .sdr)
    let ac3 = offer(sdr, [audio(1, .ac3, 6, "en", nil)], [])
    var refusing = offer(sdr, [audio(1, .aac, 2, "en", nil)], [])
    refusing.policy = ServerPolicy(directPlayAllowed: false, directStreamAllowed: true, transcodeAllowed: true, serverReasons: ["ContainerNotSupported"])
    var refusingAll = refusing
    refusingAll.policy.directStreamAllowed = false
    let twoLanguages = offer(sdr, [audio(1, .aac, 2, "fre", nil), audio(2, .aac, 2, "jpn", nil)], [])
    let pgs = offer(sdr, [audio(1, .aac, 2, "en", nil)], [subtitle(3, .pgs, "fr", false)])
    var smart = s { $0.subtitles.mode = .smart; $0.subtitles.languages = ["fr"]; $0.playback.preferredAudioLanguages = ["fr"] }
    let smartSubs = [subtitle(4, .srt, "fre", false), subtitle(5, .ass, "fre", true)]
    var unknown = caps(.unknown(reason: "not implemented"), [])
    unknown.video.hardwareProbeOK = false
    unknown.audio = AudioCapabilities()

    var all: [DecisionInput] = [
        input(twoLanguages, spk2, Settings(), originalLanguage: "ja"),
        input(twoLanguages, spk2, Settings()),
        input(twoLanguages, spk2, Settings(), originalLanguage: "ko"),
        input(offer(sdr, [audio(1, .aac, 2, "en", nil)], []), spk2, Settings()),
        input(offer(uhd, [audio(1, .eac3, 6, "en", nil)], []), caps(hdrOn(), [device("avr", 8, [])]), Settings()),
        input(offer(uhd, [audio(1, .aac, 2, "en", nil)], []), caps(.supportedButOff, [device("spk", 2, [])]), Settings()),
        input(offer(uhd, [], []), caps(hdrOn(), [device("spk", 2, [])]), s { $0.video.hdr = .forceSDR }),
        input(offer(video(.hevc, 3840, 2160, 10, .dolbyVision(profile: 5, compat: .none, enhancementLayer: false)), [], []), caps(hdrOn(), [device("spk", 2, [])]), Settings()),
        input(offer(video(.hevc, 3840, 2160, 10, .dolbyVision(profile: 7, compat: .hdr10, enhancementLayer: true)), [], []), spk2, Settings()),
        input(offer(uhd, [audio(1, .trueHD, 8, "en", .dolbyAtmos)], []), caps(hdrOn(), [device("avr", 8, BitstreamFormat.all)]), passthroughOn()),
        input(offer(sdr, [audio(1, .trueHD, 8, "en", .dolbyAtmos)], []), spdif, passthroughOn()),
        input(offer(sdr, [audio(1, .eac3, 6, "en", nil)], []), spdif, passthroughOn()),
        input(offer(sdr, [audio(1, .dtsHD, 8, "en", nil)], []), spdif, passthroughOn()),
        input(offer(sdr, [audio(1, .flac, 6, "en", nil)], []), spdif, { var p = passthroughOn(); p.audio.ac3Reencode = true; return p }()),
        input(offer(sdr, [audio(1, .dts, 6, "en", nil)], []), caps(.unsupported, [device("avr", 8, BitstreamFormat.all)]), { var p = passthroughOn(); p.audio.passthroughFormats = [.ac3]; return p }()),
        input(ac3, caps(.unsupported, [device("hts", 6, [])]), Settings()),
        input(ac3, caps(.unsupported, [device("avr", 8, [])]), Settings()),
        input(ac3, caps(.unsupported, [device("hp", 2, [])]), Settings()),
        input(ac3, caps(.unsupported, [device("avr", 8, [])]), s { $0.audio.channels = .stereo }),
        input(offer(vp9, [], []), spk2, Settings()),
        input(offer(vp9, [], []), spk2, s { $0.playback.transcodeWithoutHwdecMinHeight = 2160 }),
        input(offer(prores, [], []), spk2, Settings()),
        input(offer(prores, [], []), spk2, s { $0.playback.allowTranscode = false }),
        input(refusing, spk2, Settings()),
        input(refusingAll, spk2, Settings()),
        input(offer(video(.hevc, 3840, 2160, 10, .sdr), [], []), spk2, s { $0.playback.maxBitrate = 20_000_000 }),
        input(pgs, spk2, Settings(), subtitle: .index(3)),
        input(pgs, spk2, s { $0.playback.maxBitrate = 1_000_000 }, subtitle: .index(3)),
        input(offer(sdr, [audio(1, .trueHD, 8, "eng", nil), audio(2, .aac, 2, "fre", nil), audio(3, .ac3, 6, "fra", nil)], []), caps(.unsupported, [device("avr", 8, [])]), s { $0.playback.preferredAudioLanguages = ["fr"] }),
        input(offer(sdr, [audio(1, .aac, 2, "fre", nil)], smartSubs), spk2, smart),
        input(offer(uhd, [audio(1, .trueHD, 8, "en", .dolbyAtmos)], []), unknown, passthroughOn()),
        input(offer(uhd, [audio(1, .aac, 2, "en", nil)], []), caps(hdrOn(), [device("spk", 2, [])]), Settings()),
    ]
    smart.playback.preferredAudioLanguages = []
    all.append(input(offer(sdr, [audio(1, .aac, 2, "eng", nil)], smartSubs), spk2, smart))
    let titled = { (index: Int, title: String) -> SubtitleStream in
        var t = subtitle(index, .srt, "fre", false)
        t.title = title
        return t
    }
    var sdh = titled(4, "Français SDH")
    sdh.hearingImpaired = true
    all.append(input(offer(sdr, [audio(1, .aac, 2, "eng", nil)], [titled(3, "Français (forcés)"), sdh, titled(5, "Français")]), spk2, s { $0.subtitles.mode = .always; $0.subtitles.languages = ["fr"] }))
    all.append(input(offer(sdr, [audio(1, .aac, 2, "fre", nil)], [titled(5, "Français"), titled(3, "Signs & Songs")]), spk2, s { $0.subtitles.mode = .forcedOnly; $0.subtitles.languages = ["fr"] }))
    var serverReasons = offer(prores, [], [])
    serverReasons.policy.serverReasons = ["VideoCodecNotSupported"]
    all.append(input(serverReasons, spk2, s { $0.playback.allowTranscode = false }))
    return all
}

private func outcome(_ i: DecisionInput) -> Result<PlaybackDecision, Unplayable> {
    Result { () throws(Unplayable) in try DecisionEngine.decide(i) }
}

@Test func engineStepNeverChangesTheDeliveryOutsideAirPlay() throws {
    var pip = MPVAbilities.current(.tvOS)
    pip.pictureInPicture = true
    let abilities = [MPVAbilities.current(.macOS), MPVAbilities.current(.tvOS), pip]
    var checked = 0
    for scenario in desktopScenarios() {
        // The fixtures are MKV; as MP4 the system player becomes eligible.
        for container in ["mkv", "mp4"] {
            var parity = scenario
            parity.offer = inContainer(container, scenario.offer)
            let reference = outcome(parity)
            if case .success(let d) = reference {
                #expect(d.engine == .mpv)
                #expect(engineReasons(d).isEmpty)
            }
            for mpv in abilities {
                for purpose in [PlaybackPurpose.local, .pictureInPicture] {
                    for choice in PlayerEngineChoice.allCases {
                        var i = parity
                        i.engine = EngineContext(choice: choice, mpv: mpv, purpose: purpose)
                        switch (reference, outcome(i)) {
                        case (.success(let a), .success(let b)):
                            #expect(b.delivery == a.delivery, "\(container) \(choice) \(purpose): \(scenario.offer.source.video)")
                            #expect(engineReasons(b).count == 1, "\(b.reasons)")
                        case (.failure, .failure):
                            break
                        case let (a, b):
                            Issue.record("outcome changed: \(a) → \(b)")
                        }
                        checked += 1
                    }
                }
            }
        }
    }
    #expect(checked == 36 * 2 * 3 * 2 * 2)
}

// MARK: - Match frame rate and dynamic range (D12)

@Test func matchDisplayLetsTheNativePlayerSwitchTheTVToHDR() throws {
    // tvOS, TV in SDR mode, able to switch itself to HDR / Dolby Vision.
    let c = caps(.supportedButOff, [spk], os: .tvOS, dolbyVision: true, switchesToHDR: true)
    let hdr10 = mp4(video(.hevc, 3840, 2160, 10, .hdr10), [aac])

    let off = try decide(hdr10, c, context())
    #expect(off.engine == .mpv)
    #expect(engineReasons(off).map(\.code) == [ReasonCode.engineMPV])
    #expect(off.video == .toneMapToSDR(reason: "Test TV supports HDR but HDR is off in the OS"))

    var match = Settings()
    match.video.matchDisplay = true
    let on = try decide(hdr10, c, match, context())
    #expect(on.engine == .native)
    #expect(engineReasons(on).map(\.code) == [ReasonCode.engineNativeHDR])
    #expect(on.video == .hdrPassthrough(format: "HDR10"))
    #expect(on.label == .directPlay)

    let dv = try decide(mp4(video(.hevc, 3840, 2160, 10, dv81), [aac]), c, match, context())
    #expect(dv.engine == .native)
    #expect(engineReasons(dv).map(\.code) == [ReasonCode.engineNativeDV])
    #expect(dv.video == .hdrPassthrough(format: "Dolby Vision"))

    // mpv on the same TV, still unable to output HDR: tone-mapped, and why.
    let mpv = try decide(hdr10, c, match, context(.alwaysMPV))
    #expect(mpv.video == .toneMapToSDR(reason: "mpv cannot output HDR on this device"))
}

@Test func dolbyVisionOnTheNativePlayerWithoutADolbyVisionDisplayIsMappedBySystemAndSaysWhy() throws {
    // AirPlay puts a Dolby Vision MP4 on the system player; the display is SDR.
    let o = mp4(video(.hevc, 3840, 2160, 10, dv81), [aac])
    let d = try decide(o, caps(.unsupported, [spk], dolbyVision: nil), context(.automatic, mpvWithHDR, .airPlay))
    #expect(d.engine == .native)
    #expect(d.video == .dolbyVisionReshape(output: "SDR"))
    #expect(reason(d, ReasonCode.dvReshape)?.message == "Dolby Vision: mapped by the system player; output as SDR. The display does not receive a Dolby Vision signal")
    #expect(reason(d, ReasonCode.hdrTonemap)?.message == "Test TV is not HDR capable")
    #expect(d.label == .localDecode)
}
