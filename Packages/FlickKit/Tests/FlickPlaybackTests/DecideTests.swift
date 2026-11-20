import Foundation
import Testing
import FlickCore
@testable import FlickPlayback

// Scenario tests of the decision engine: the 27 `#[test]` of
// `DESK/crates/playback/src/tests.rs`, same order and assertions, run with
// `engine: .desktopParity`; then the Apple additions (D5, engine-step marker,
// JSON of `TrackRequest`, error message).

@Test func originalAudioFollowsTheLanguageTheTitleWasMadeIn() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let o = offer(
        video(.h264, 1920, 1080, 8, .sdr),
        [audio(1, .aac, 2, "fre", nil), audio(2, .aac, 2, "jpn", nil)],
        []
    )
    let s = Settings()
    let pick = { (original: String?) throws -> Int? in
        try DecisionEngine.decide(input(o, c, s, originalLanguage: original)).audioStream
    }
    #expect(try pick("ja") == 2)
    // Unknown, or not among the tracks: the file's own default.
    #expect(try pick(nil) == 1)
    #expect(try pick("ko") == 1)
}

@Test func h264StereoIsPlainDirectPlayOnGPU() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "en", nil)], [])
    let d = try run(o, c, Settings())
    #expect(d.label == .directPlay)
    #expect(d.delivery == .direct)
    #expect(d.hardwareDecode == true)
    #expect(d.video == .sdr)
    guard case .pcm(_, 2, false, _) = d.audio else { Issue.record("expected 2-channel PCM without downmix, got \(d.audio)"); return }
}

@Test func hdr10OnHDRDisplayIsPassthrough() throws {
    let c = caps(hdrOn(), [device("avr", 8, [])])
    let o = offer(video(.hevc, 3840, 2160, 10, .hdr10), [audio(1, .eac3, 6, "en", nil)], [])
    let d = try run(o, c, Settings())
    #expect(d.video == .hdrPassthrough(format: "HDR10"))
    #expect(d.label == .directPlay)
}

@Test func hdr10WithOSHDROffIsTonemappedAndSaysWhy() throws {
    let c = caps(.supportedButOff, [device("spk", 2, [])])
    let o = offer(video(.hevc, 3840, 2160, 10, .hdr10), [audio(1, .aac, 2, "en", nil)], [])
    let d = try run(o, c, Settings())
    guard case .toneMapToSDR(let reason) = d.video else { Issue.record("expected tone mapping, got \(d.video)"); return }
    #expect(reason.contains("HDR is off"), "\(reason)")
    #expect(d.label == .localDecode)
    // Tone mapping is local: the server still sends the original file.
    #expect(d.delivery == .direct)
}

@Test func forceSDRSettingWinsOverHDRDisplay() throws {
    let c = caps(hdrOn(), [device("spk", 2, [])])
    var s = Settings()
    s.video.hdr = .forceSDR
    let o = offer(video(.hevc, 3840, 2160, 10, .hdr10), [], [])
    let plan = try run(o, c, s).video
    guard case .toneMapToSDR = plan else { Issue.record("expected tone mapping, got \(plan)"); return }
}

@Test func dolbyVisionIsNeverClaimedAsDolbyVisionOutput() throws {
    let c = caps(hdrOn(), [device("spk", 2, [])])
    let dv = DynamicRange.dolbyVision(profile: 5, compat: .none, enhancementLayer: false)
    let o = offer(video(.hevc, 3840, 2160, 10, dv), [], [])
    let d = try run(o, c, Settings())
    #expect(d.video == .dolbyVisionReshape(output: "HDR10 (PQ)"))
    #expect(d.reasons.contains { $0.message.contains("does not receive a Dolby Vision signal") })
    #expect(d.label == .localDecode)
}

@Test func dolbyVisionFELIsReportedAsIgnored() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let dv = DynamicRange.dolbyVision(profile: 7, compat: .hdr10, enhancementLayer: true)
    let d = try run(offer(video(.hevc, 3840, 2160, 10, dv), [], []), c, Settings())
    #expect(has(d, ReasonCode.dvFELIgnored))
    #expect(d.video == .dolbyVisionReshape(output: "SDR"))
}

@Test func truehdAtmosBitstreamsWhenTheReceiverAcceptsIt() throws {
    let c = caps(hdrOn(), [device("avr", 8, BitstreamFormat.all)])
    let o = offer(
        video(.hevc, 3840, 2160, 10, .hdr10),
        [audio(1, .trueHD, 8, "en", .dolbyAtmos)],
        []
    )
    let d = try run(o, c, passthroughOn())
    #expect(d.audio == .bitstream(format: .trueHD, device: "avr", reencoded: false))
    #expect(d.label == .directPlay)
}

@Test func truehdAtmosOnSPDIFDecodesAndDeclaresAtmosLost() throws {
    // Mirrors the validated Realtek S/PDIF output: AC3 + DTS only.
    let c = caps(.unsupported, [device("spdif", 2, [.ac3, .dts])])
    let o = offer(
        video(.h264, 1920, 1080, 8, .sdr),
        [audio(1, .trueHD, 8, "en", .dolbyAtmos)],
        []
    )
    let d = try run(o, c, passthroughOn())
    #expect(d.audio == .pcm(sourceChannels: 8, outputChannels: 2, downmix: true, spatialLost: true))
    #expect(has(d, ReasonCode.bitstreamUnavailable))
    #expect(has(d, ReasonCode.spatialLost))
    #expect(d.label == .localDecode)
}

@Test func eac3IsNotForcedOntoSPDIF() throws {
    // The regression this engine exists for: mpv fails (no PCM fallback) when
    // a refused format is forced. E-AC3 must be decoded, not bitstreamed.
    let c = caps(.unsupported, [device("spdif", 2, [.ac3, .dts])])
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .eac3, 6, "en", nil)], [])
    let d = try run(o, c, passthroughOn())
    guard case .pcm = d.audio else { Issue.record("\(d.audio)"); return }
}

@Test func dtsHDFallsBackToDTSCoreWhenOnlyDTSIsAccepted() throws {
    let c = caps(.unsupported, [device("spdif", 2, [.ac3, .dts])])
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .dtsHD, 8, "en", nil)], [])
    let d = try run(o, c, passthroughOn())
    #expect(d.audio == .bitstream(format: .dts, device: "spdif", reencoded: false))
    #expect(has(d, ReasonCode.bitstreamDTSCore))
}

@Test func ac3ReencodeCarriesSurroundOverSPDIFAndSaysItIsLossy() throws {
    let c = caps(.unsupported, [device("spdif", 2, [.ac3, .dts])])
    var s = passthroughOn()
    s.audio.ac3Reencode = true
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .flac, 6, "en", nil)], [])
    let d = try run(o, c, s)
    #expect(d.audio == .bitstream(format: .ac3, device: "spdif", reencoded: true))
    #expect(has(d, ReasonCode.ac3Reencode))
}

/// R-T9-2: MPVKit has no `ac3` encoder, so the re-encode is not planned on
/// any Apple platform: the plan is PCM, as if the setting were off.
@Test func ac3ReencodeIsNotPlannedWithoutTheEncoder() throws {
    let c = caps(.unsupported, [device("spdif", 2, [.ac3])])
    var s = passthroughOn()
    s.audio.ac3Reencode = true
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .flac, 6, "en", nil)], [])
    let macOS = EngineContext(choice: .alwaysMPV, mpv: MPVAbilities.current(.macOS), purpose: .local)
    #expect(!MPVAbilities.current(.macOS).ac3Encoder && !MPVAbilities.current(.iOS).ac3Encoder && !MPVAbilities.current(.tvOS).ac3Encoder)
    let d = try DecisionEngine.decide(input(o, c, s, engine: macOS))
    #expect(d.audio == .pcm(sourceChannels: 6, outputChannels: 2, downmix: true, spatialLost: false))
    #expect(!has(d, ReasonCode.ac3Reencode))
    s.audio.ac3Reencode = false
    #expect(try DecisionEngine.decide(input(o, c, s, engine: macOS)).audio == d.audio)
}

@Test func passthroughRespectsUserFormatSelection() throws {
    let c = caps(.unsupported, [device("avr", 8, BitstreamFormat.all)])
    var s = passthroughOn()
    s.audio.passthroughFormats = [.ac3]
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .dts, 6, "en", nil)], [])
    let d = try run(o, c, s)
    guard case .pcm(_, 8, false, _) = d.audio else { Issue.record("expected 8-channel PCM without downmix, got \(d.audio)"); return }
}

@Test func surroundIsKeptOnSurroundDevicesAndDownmixedOnStereo() throws {
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .ac3, 6, "en", nil)], [])
    let d51 = try run(o, caps(.unsupported, [device("hts", 6, [])]), Settings())
    #expect(d51.audio == .pcm(sourceChannels: 6, outputChannels: 6, downmix: false, spatialLost: false))
    #expect(d51.label == .directPlay)

    let d71 = try run(o, caps(.unsupported, [device("avr", 8, [])]), Settings())
    #expect(d71.audio == .pcm(sourceChannels: 6, outputChannels: 8, downmix: false, spatialLost: false))

    let d20 = try run(o, caps(.unsupported, [device("hp", 2, [])]), Settings())
    guard case .pcm(_, 2, true, _) = d20.audio else { Issue.record("expected a stereo downmix, got \(d20.audio)"); return }
    #expect(d20.label == .localDecode)
}

@Test func channelOverrideBeatsOSLayout() throws {
    var s = Settings()
    s.audio.channels = .stereo
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .ac3, 6, "en", nil)], [])
    let d = try run(o, caps(.unsupported, [device("avr", 8, [])]), s)
    guard case .pcm(_, 2, true, _) = d.audio else { Issue.record("expected a stereo downmix, got \(d.audio)"); return }
}

/// Apple TV to an AV receiver: the PCM keeps the source's channel count, so
/// the receiver can upmix a stereo file itself instead of getting 7.1 with six
/// silent channels. A 7.1 file on a 5.1 route is downmixed; the user's
/// override still wins.
@Test func pcmKeepsTheSourceChannelCountOnAppleTV() throws {
    let mpv = EngineContext(choice: .alwaysMPV, mpv: MPVAbilities.current(.tvOS), purpose: .local)
    func plan(_ source: Int, route: Int, os: OSKind, _ s: Settings = Settings()) throws -> PlaybackDecision {
        let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .flac, source, "en", nil)], [])
        return try DecisionEngine.decide(input(o, caps(.unsupported, [device("hdmi", route, [])], os: os), s, engine: mpv))
    }
    for os in [OSKind.tvOS, .iOS] {
        #expect(try plan(2, route: 8, os: os).audio == .pcm(sourceChannels: 2, outputChannels: 2, downmix: false, spatialLost: false))
        #expect(try plan(6, route: 8, os: os).audio == .pcm(sourceChannels: 6, outputChannels: 6, downmix: false, spatialLost: false))
    }
    let down = try plan(8, route: 6, os: .tvOS)
    #expect(down.audio == .pcm(sourceChannels: 8, outputChannels: 6, downmix: true, spatialLost: false))
    #expect(has(down, ReasonCode.downmix))
    var six = Settings()
    six.audio.channels = .surround51
    #expect(try plan(2, route: 8, os: .tvOS, six).audio == .pcm(sourceChannels: 2, outputChannels: 6, downmix: false, spatialLost: false))
    // The rule itself, for every platform.
    #expect(DecisionEngine.pcmOutputChannels(source: 2, device: 8, override: nil, os: .tvOS) == 2)
    #expect(DecisionEngine.pcmOutputChannels(source: 2, device: 8, override: nil, os: .other) == 8)
    #expect(DecisionEngine.pcmOutputChannels(source: 2, device: 8, override: 6, os: .iOS) == 6)
}

/// The Mac mirrors the desktop: the mixer runs at the device's channel count.
@Test func macOSStillMixesToTheDeviceChannelCount() throws {
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .flac, 2, "en", nil)], [])
    let d = try run(o, caps(.unsupported, [device("avr", 8, [])], os: .macOS), Settings())
    #expect(d.audio == .pcm(sourceChannels: 2, outputChannels: 8, downmix: false, spatialLost: false))
    #expect(DecisionEngine.pcmOutputChannels(source: 2, device: 8, override: nil, os: .macOS) == 8)
    #expect(DecisionEngine.pcmOutputChannels(source: 8, device: 2, override: nil, os: .macOS) == 2)
    #expect(DecisionEngine.pcmOutputChannels(source: 2, device: 8, override: 6, os: .macOS) == 6)
}

@Test func missingGPUDecoderIsCPUDecodeNotTranscodeByDefault() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let o = offer(video(.vp9, 3840, 2160, 10, .sdr), [], [])
    let d = try run(o, c, Settings())
    #expect(d.delivery == .direct)
    #expect(d.hardwareDecode == false)
    #expect(has(d, ReasonCode.swdec))
}

@Test func transcodePolicyForHeavyCPUDecodeIsOptIn() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var s = Settings()
    s.playback.transcodeWithoutHwdecMinHeight = 2160
    let o = offer(video(.vp9, 3840, 2160, 10, .sdr), [], [])
    let d = try run(o, c, s)
    #expect(d.label == .serverTranscode)
    guard case .transcode(video: .some(.hevc), _, _, _, _, _) = d.delivery else { Issue.record("expected an HEVC transcode, got \(d.delivery)"); return }
}

@Test func unknownCodecRequiresTranscode() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let o = offer(video(.other("prores"), 1920, 1080, 10, .sdr), [], [])
    let d = try run(o, c, Settings())
    #expect(d.label == .serverTranscode)
}

@Test func unplayableWhenTranscodeDisabled() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var s = Settings()
    s.playback.allowTranscode = false
    let o = offer(video(.other("prores"), 1920, 1080, 10, .sdr), [], [])
    let err = try #require(#expect(throws: Unplayable.self) { try DecisionEngine.decide(input(o, c, s)) })
    #expect(err.reasons.contains { $0.severity == .blocking })
}

@Test func serverRefusingDirectPlayGetsRemuxThenTranscode() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "en", nil)], [])
    o.policy = ServerPolicy(
        directPlayAllowed: false,
        directStreamAllowed: true,
        transcodeAllowed: true,
        serverReasons: ["ContainerNotSupported"]
    )
    var d = try run(o, c, Settings())
    #expect(d.label == .directStream)
    #expect(has(d, ReasonCode.serverReason))

    o.policy.directStreamAllowed = false
    d = try run(o, c, Settings())
    #expect(d.label == .serverTranscode)
    #expect(has(d, ReasonCode.serverForcedTranscode))
}

@Test func bitrateLimitTriggersCappedTranscode() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var s = Settings()
    s.playback.maxBitrate = 20_000_000
    let o = offer(video(.hevc, 3840, 2160, 10, .sdr), [], [])
    let d = try run(o, c, s)
    guard case .transcode(_, _, maxBitrate: .some(20_000_000), _, _, _) = d.delivery else { Issue.record("expected a transcode capped at 20 Mb/s, got \(d.delivery)"); return }
    #expect(d.reasons.contains { $0.code == ReasonCode.bitrateLimit && $0.message == "Source bitrate 60.0 Mb/s exceeds the 20.0 Mb/s limit" })
}

@Test func pgsIsRenderedLocallyInDirectPlayButBurnedWhenTranscoding() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let subs = [subtitle(3, .pgs, "fr", false)]
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "en", nil)], subs)
    let pick = { (o: SourceOffer, s: Settings) throws -> PlaybackDecision in
        try DecisionEngine.decide(input(o, c, s, subtitle: .index(3)))
    }
    #expect(try pick(o, Settings()).subtitles == .local(index: 3, external: false))

    var s = Settings()
    s.playback.maxBitrate = 1_000_000
    let d = try pick(o, s)
    #expect(d.subtitles == .burnIn(index: 3))
    guard case .transcode(_, _, _, _, _, burnSubtitle: .some(3)) = d.delivery else { Issue.record("expected subtitle 3 burned in, got \(d.delivery)"); return }
}

@Test func audioLanguagePreferencePicksRichestTrack() throws {
    let c = caps(.unsupported, [device("avr", 8, [])])
    var s = Settings()
    s.playback.preferredAudioLanguages = ["fr"]
    let o = offer(
        video(.h264, 1920, 1080, 8, .sdr),
        [
            audio(1, .trueHD, 8, "eng", nil),
            audio(2, .aac, 2, "fre", nil),
            audio(3, .ac3, 6, "fra", nil),
        ],
        []
    )
    #expect(try run(o, c, s).audioStream == 3)
}

@Test func smartSubtitlesShowForcedOnlyWhenAudioIsUnderstood() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var s = Settings()
    s.subtitles.mode = .smart
    s.subtitles.languages = ["fr"]
    let subs = [subtitle(4, .srt, "fre", false), subtitle(5, .ass, "fre", true)]

    // French audio: only the forced French track.
    s.playback.preferredAudioLanguages = ["fr"]
    let fr = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "fre", nil)], subs)
    #expect(try run(fr, c, s).subtitles == .local(index: 5, external: false))

    // English audio: full French subtitles.
    let en = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "eng", nil)], subs)
    #expect(try run(en, c, s).subtitles == .local(index: 4, external: false))
}

@Test func fullSubtitlesSkipTracksTitledForcedEvenWithoutTheFlag() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let sdr = { video(.h264, 1920, 1080, 8, .sdr) }
    var s = Settings()
    s.subtitles.mode = .always
    s.subtitles.languages = ["fr"]
    let titled = { (index: Int, title: String) -> SubtitleStream in
        var t = subtitle(index, .srt, "fre", false)
        t.title = title
        return t
    }
    // Forced track listed first and only named so; SDH before the plain one.
    var sdh = titled(4, "Français SDH")
    sdh.hearingImpaired = true
    let subs = [titled(3, "Français (forcés)"), sdh, titled(5, "Français")]
    var o = offer(sdr(), [audio(1, .aac, 2, "eng", nil)], subs)
    #expect(try run(o, c, s).subtitles == .local(index: 5, external: false))

    s.subtitles.mode = .forcedOnly
    o = offer(sdr(), [audio(1, .aac, 2, "fre", nil)], [titled(5, "Français"), titled(3, "Signs & Songs")])
    #expect(try run(o, c, s).subtitles == .local(index: 3, external: false))
}

@Test func unknownPlatformCapabilitiesStayConservative() throws {
    var c = caps(.unknown(reason: "not implemented"), [])
    c.video.hardwareProbeOK = false
    c.audio = AudioCapabilities()
    let o = offer(
        video(.hevc, 3840, 2160, 10, .hdr10),
        [audio(1, .trueHD, 8, "en", .dolbyAtmos)],
        []
    )
    let d = try run(o, c, passthroughOn())
    guard case .toneMapToSDR = d.video else { Issue.record("never promise HDR when unknown"); return }
    guard case .pcm(_, _, _, true) = d.audio else { Issue.record("never promise bitstream when unknown"); return }
    #expect(d.hardwareDecode == nil)
}

@Test func clientProfileNeverLimitsToBrowserCodecs() {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let p = ClientProfiles.make(caps: c, settings: Settings())
    for codec in [VideoCodec.hevc, .av1, .vp9] {
        #expect(p.videoCodecs.contains(codec))
    }
    for codec in [AudioCodec.trueHD, .dtsHD, .eac3, .flac] {
        #expect(p.audioCodecs.contains(codec))
    }
    #expect(p.containers.contains("mkv"))
    #expect(p.maxAudioChannels == 8)
}

// MARK: - Apple additions

/// D1/D5: the spike's `hdrOutput` is tested both ways. HDR display active,
/// but mpv cannot drive it: tone-map locally and say so.
@Test func mpvWithoutHDROutputTonemapsAndSaysWhy() throws {
    let c = caps(hdrOn(), [device("spk", 2, [])])
    let o = offer(video(.hevc, 3840, 2160, 10, .hdr10), [audio(1, .aac, 2, "en", nil)], [])
    let noHDR = EngineContext(choice: .automatic, mpv: MPVAbilities.current(.tvOS), purpose: .local)
    let d = try DecisionEngine.decide(input(o, c, Settings(), engine: noHDR))
    #expect(d.video == .toneMapToSDR(reason: "mpv cannot output HDR on this device"))
    #expect(d.reasons.contains { $0.code == ReasonCode.hdrTonemap && $0.message == "HDR10 tone-mapped to SDR: mpv cannot output HDR on this device" })
    #expect(!has(d, ReasonCode.hdrPassthrough))
    #expect(d.label == .localDecode)
    #expect(d.delivery == .direct)
    #expect(d.engine == .mpv)

    let macOS = EngineContext(choice: .automatic, mpv: MPVAbilities.current(.macOS), purpose: .local)
    #expect(try DecisionEngine.decide(input(o, c, Settings(), engine: macOS)).video == .hdrPassthrough(format: "HDR10"))
}

/// D5, Dolby Vision branch: reshaped to SDR, and the tone-map reason says
/// it is mpv's limit, not the display's.
@Test func mpvWithoutHDROutputReshapesDolbyVisionToSDRAndSaysWhy() throws {
    let c = caps(hdrOn(), [device("spk", 2, [])])
    let dv = DynamicRange.dolbyVision(profile: 5, compat: .none, enhancementLayer: false)
    let o = offer(video(.hevc, 3840, 2160, 10, dv), [], [])
    let noHDR = EngineContext(choice: .alwaysMPV, mpv: MPVAbilities(hdrOutput: false, pictureInPicture: false, colorspaceHintAtRuntime: false), purpose: .local)
    let d = try DecisionEngine.decide(input(o, c, Settings(), engine: noHDR))
    #expect(d.video == .dolbyVisionReshape(output: "SDR"))
    #expect(d.reasons.contains { $0.code == ReasonCode.hdrTonemap && $0.severity == .info && $0.message == "mpv cannot output HDR on this device" })
    #expect(d.label == .localDecode)
}

/// The engine step is skipped by `desktopParity`'s marker, not by its values:
/// the same abilities in another context still get an engine reason.
@Test func onlyDesktopParitySkipsTheEngineStep() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    let o = offer(video(.h264, 1920, 1080, 8, .sdr), [audio(1, .aac, 2, "en", nil)], [])
    let parity = EngineContext.desktopParity
    #expect(parity.skipsEngineStep)
    let lookalike = EngineContext(choice: parity.choice, mpv: parity.mpv, purpose: parity.purpose)
    #expect(!lookalike.skipsEngineStep)
    #expect(lookalike != parity)

    #expect(try DecisionEngine.decide(input(o, c, Settings(), engine: parity)).reasons.allSatisfy { !$0.code.hasPrefix("engine-") })
    let d = try DecisionEngine.decide(input(o, c, Settings(), engine: lookalike))
    #expect(d.reasons.filter { $0.code.hasPrefix("engine-") }.map(\.code) == [ReasonCode.engineAlwaysMPV])
}

@Test func trackRequestJSONIsTaggedByType() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let cases: [(TrackRequest, String)] = [
        (.auto, #"{"type":"auto"}"#),
        (.off, #"{"type":"off"}"#),
        (.index(3), #"{"index":3,"type":"index"}"#),
    ]
    for (request, json) in cases {
        #expect(String(decoding: try encoder.encode(request), as: UTF8.self) == json)
        #expect(try JSONDecoder().decode(TrackRequest.self, from: Data(json.utf8)) == request)
    }
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(TrackRequest.self, from: Data(#"{"type":"Index","index":3}"#.utf8)) }
}

@Test func unplayableMessageListsOnlyBlockingReasons() throws {
    let c = caps(.unsupported, [device("spk", 2, [])])
    var s = Settings()
    s.playback.allowTranscode = false
    var o = offer(video(.other("prores"), 1920, 1080, 10, .sdr), [], [])
    o.policy.serverReasons = ["VideoCodecNotSupported"]
    let err = try #require(#expect(throws: Unplayable.self) { try DecisionEngine.decide(input(o, c, s)) })
    // Degraded (codec) and info (server) reasons are kept but left out of the message.
    #expect(err.reasons.contains { $0.code == ReasonCode.videoCodecUnsupported && $0.severity == .degraded })
    #expect(err.reasons.contains { $0.code == ReasonCode.serverReason && $0.severity == .info })
    #expect(err.message == "This title cannot be played with the current settings: Transcoding is disabled in settings and the media cannot be played directly.")

    let several = Unplayable(reasons: [
        DecisionReason(code: "a", severity: .blocking, message: "First"),
        DecisionReason(code: "b", severity: .info, message: "Ignored"),
        DecisionReason(code: "c", severity: .blocking, message: "Second"),
    ])
    #expect(several.message == "This title cannot be played with the current settings: First; Second.")
    #expect(several.errorDescription == several.message)
    #expect((several as any Error).localizedDescription == several.message)
}
