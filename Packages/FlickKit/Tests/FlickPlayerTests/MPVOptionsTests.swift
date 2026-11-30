import Foundation
import Testing
import FlickCore
@testable import FlickPlayer

// Port of `DESK/crates/player/src/options.rs` tests, plus the init options
// (`DESK/crates/player/src/engine.rs` and the MPVKit spike) and the build's
// missing filters (`acompressor`, `loudnorm`, `alimiter`, encoder `ac3`).

private func decision(_ video: VideoOutputPlan, _ audio: AudioOutputPlan) -> PlaybackDecision {
    PlaybackDecision(
        label: .directPlay,
        sourceID: "s",
        delivery: .direct,
        videoStream: 0,
        audioStream: 1,
        video: video,
        audio: audio,
        subtitles: .none,
        hardwareDecode: true,
        reasons: []
    )
}

private func display(_ hdr: HDRState) -> DisplayCapabilities {
    DisplayCapabilities(id: "d", name: "d", isPrimary: true, width: 3840, height: 2160, hdr: hdr)
}

private func device() -> AudioDevice {
    AudioDevice(id: "x", mpvName: "coreaudio/x", name: "AVR", connection: .hdmi, channels: 8, passthrough: .probed(formats: [.trueHD]))
}

/// The value mpv ends up with: the last assignment wins.
private func get(_ p: MPVOptions.PropertyList, _ k: String) -> MPVNode? {
    p.last { $0.name == k }?.value
}

private func get(_ p: [(String, String)], _ k: String) -> String? {
    p.last { $0.0 == k }?.1
}

private let untouchedTrueHD = AudioOutputPlan.bitstream(format: .trueHD, device: "AVR", reencoded: false)
private let stereo = AudioOutputPlan.pcm(sourceChannels: 2, outputChannels: 2, downmix: false, spatialLost: false)

@Suite struct MPVOptionsTests {
    // MARK: - Ported from options.rs

    @Test func bitstreamSetsExactlyOneSPDIFFormatAndDevice() {
        let d = decision(.sdr, untouchedTrueHD)
        let p = MPVOptions.decision(d, settings: Settings(), display: nil, device: device())
        #expect(get(p, "audio-spdif") == .string("truehd"))
        #expect(p.filter { $0.name == "audio-spdif" }.count == 1)
        #expect(get(p, "audio-device") == .string("coreaudio/x"))
        #expect(get(p, "audio-exclusive") == .flag(true))
    }

    @Test func pcmClearsSPDIFAndPinsLayout() {
        let d = decision(.sdr, .pcm(sourceChannels: 8, outputChannels: 6, downmix: true, spatialLost: false))
        let p = MPVOptions.decision(d, settings: Settings(), display: nil, device: device())
        #expect(get(p, "audio-spdif") == .string(""))
        #expect(get(p, "audio-channels") == .string("5.1"))
    }

    @Test func hdrPassthroughSignalsPQWithDisplayPeak() {
        let active = display(.active(maxLuminance: 800, minLuminance: nil, maxFullFrameLuminance: nil))
        let p = MPVOptions.videoTarget(.hdrPassthrough(format: "HDR10"), display: active)
        #expect(get(p, "target-trc") == .string("pq"))
        #expect(get(p, "target-peak") == .double(800))
    }

    @Test func tonemapNeverSignalsHDREvenOnHDRDisplay() {
        let active = display(.active(maxLuminance: nil, minLuminance: nil, maxFullFrameLuminance: nil))
        let p = MPVOptions.videoTarget(.toneMapToSDR(reason: "x"), display: active)
        #expect(get(p, "target-colorspace-hint") == .string("no"))
    }

    @Test func subtitleBackgroundUsesAlphaPrefixedColour() {
        var s = Settings()
        s.subtitles.backgroundOpacity = 0.5
        s.subtitles.background = "#101010"
        #expect(get(MPVOptions.base(s), "sub-back-color") == .string("#80101010"))
    }

    /// The cap is a `scale` filter, which only takes frames in system memory:
    /// on VideoToolbox frames mpv drops it (spike). Below the top setting the
    /// decoder therefore copies back (`videotoolbox-copy`), in the base, live
    /// and per-file properties alike.
    @Test func displayLimitScalesDownOnlyBelowTheTopSetting() {
        var s = Settings()
        let d = decision(.sdr, stereo)
        #expect(get(MPVOptions.base(s), "vf") == .string(""))
        #expect(get(MPVOptions.base(s), "hwdec") == .string("videotoolbox"))
        #expect(get(MPVOptions.decision(d, settings: s, display: nil, device: nil), "hwdec") == .string("videotoolbox"))
        s.video.maxResolution = 720
        let scale = MPVNode.string("lavfi=[scale=w=-2:h='min(ih,720)']")
        #expect(get(MPVOptions.base(s), "hwdec") == .string("videotoolbox-copy"))
        #expect(get(MPVOptions.base(s), "vf") == scale)
        #expect(get(MPVOptions.live(s, playing: stereo), "hwdec") == .string("videotoolbox-copy"))
        #expect(get(MPVOptions.live(s, playing: stereo), "vf") == scale)
        let perFile = MPVOptions.decision(d, settings: s, display: nil, device: nil)
        #expect(get(perFile, "hwdec") == .string("videotoolbox-copy"))
        #expect(get(perFile, "vf") == scale)
        s.video.hardwareDecoding = .off
        #expect(get(MPVOptions.base(s), "hwdec") == .string("no"))
    }

    /// A source no taller than the limit has nothing to scale: zero-copy
    /// decoding and no filter, per file and live alike. An unknown height
    /// (or a taller one) keeps the limit.
    @Test func displayLimitLeavesASourceAlreadyUnderIt() {
        var s = Settings()
        s.video.maxResolution = 1080
        let d = decision(.sdr, stereo)
        let under = [
            MPVOptions.decision(d, settings: s, display: nil, device: nil, videoHeight: 1080),
            MPVOptions.runtime(s, playing: stereo, pip: false, videoHeight: 720),
            MPVOptions.runtime(s, playing: nil, pip: true, videoHeight: 1080),
        ]
        for p in under {
            #expect(get(p, "hwdec") == .string("videotoolbox"))
            #expect(get(p, "vf") == .string(""))
        }
        let scale = MPVNode.string("lavfi=[scale=w=-2:h='min(ih,1080)']")
        for height in [nil, 0, 2160] as [Int?] {
            let p = MPVOptions.decision(d, settings: s, display: nil, device: nil, videoHeight: height)
            #expect(get(p, "hwdec") == .string("videotoolbox-copy"), "height \(String(describing: height))")
            #expect(get(p, "vf") == scale)
        }
    }

    @Test func emptySubtitleFontUsesPlatformDefault() {
        let p = MPVOptions.base(Settings())
        #expect(get(p, "sub-font") == .string("Helvetica Neue"))
        #expect(get(p, "sub-bold") == .flag(true))
        var s = Settings()
        s.subtitles.fontFamily = "  Inter "
        #expect(get(MPVOptions.base(s), "sub-font") == .string("Inter"))
    }

    /// Desktop: `volume_boost_adds_gain_and_limiter_only_when_enabled`. This
    /// MPVKit build has no `alimiter` (R-T1-1), so the chain is the gain alone.
    @Test func volumeBoostAddsGainOnlyWhenEnabled() {
        var s = Settings()
        #expect(get(MPVOptions.base(s), "af") == .string(""))
        s.audio.volumeBoost = true
        s.audio.volumeBoostPercent = 200
        #expect(get(MPVOptions.base(s), "af") == .string("lavfi=[volume=6.02dB]"))
    }

    @Test func liveSettingsKeepTheListenersVolumeAndTheBitstreamUnfiltered() {
        var s = Settings()
        s.audio.volumeBoost = true
        s.audio.volumeBoostPercent = 200
        s.audio.normalization = .loudness
        let p = MPVOptions.live(s, playing: untouchedTrueHD)
        #expect(get(p, "volume") == nil, "a settings change never resets the playing volume")
        #expect(get(p, "af") == .string(""))
        #expect(get(MPVOptions.live(s, playing: stereo), "af") == get(MPVOptions.base(s), "af"))
    }

    @Test func untouchedBitstreamIsNeverFiltered() {
        var s = Settings()
        s.audio.volumeBoost = true
        let d = decision(.sdr, untouchedTrueHD)
        let p = MPVOptions.decision(d, settings: s, display: nil, device: device())
        #expect(get(p, "af") == .string(""))
    }

    // MARK: - Filters this MPVKit build lacks (R-T1-1)

    /// Night mode (`acompressor`) and Loudness (`loudnorm`) have no filter in
    /// MPVKit 1.1.0-n9.0.2, nor has the boost's limiter (`alimiter`): no chain
    /// ever names them, whatever the settings and the plan.
    @Test func volumeLevellingEmitsNoFilterThisBuildLacks() {
        let plans: [AudioOutputPlan] = [
            untouchedTrueHD,
            .bitstream(format: .ac3, device: "AVR", reencoded: true),
            stereo,
            .serverDetermined,
            .none,
        ]
        for normalization in Normalization.allCases {
            for boost in [false, true] {
                var s = Settings()
                s.audio.normalization = normalization
                s.audio.volumeBoost = boost
                s.audio.volumeBoostPercent = 300
                var chains = [get(MPVOptions.base(s), "af")?.asString ?? ""]
                for plan in plans {
                    chains.append(MPVOptions.audioFilter(for: plan, settings: s))
                    chains.append(get(MPVOptions.live(s, playing: plan), "af")?.asString ?? "")
                    let perFile = MPVOptions.decision(decision(.sdr, plan), settings: s, display: nil, device: device())
                    chains.append(get(perFile, "af")?.asString ?? "")
                }
                for chain in chains {
                    for missing in ["acompressor", "loudnorm", "alimiter"] {
                        #expect(!chain.contains(missing), "\(normalization) boost=\(boost): \(chain)")
                    }
                }
            }
        }
    }

    /// The `ac3` encoder is missing too, so `lavcac3enc` is never emitted; a
    /// re-encoded plan gets the PCM chain (the gain at most).
    @Test func ac3ReencodeIsNeverEmitted() {
        var s = Settings()
        s.audio.ac3Reencode = true
        let reencoded = AudioOutputPlan.bitstream(format: .ac3, device: "AVR", reencoded: true)
        #expect(MPVOptions.audioFilter(for: reencoded, settings: s) == "")
        s.audio.volumeBoost = true
        s.audio.volumeBoostPercent = 200
        #expect(MPVOptions.audioFilter(for: reencoded, settings: s) == "lavfi=[volume=6.02dB]")
        let perFile = get(MPVOptions.decision(decision(.sdr, reencoded), settings: s, display: nil, device: device()), "af")
        let live = get(MPVOptions.live(s, playing: reencoded), "af")
        #expect(perFile == .string("lavfi=[volume=6.02dB]"))
        #expect(live == .string("lavfi=[volume=6.02dB]"))
    }

    /// R-T9-2, defensive: a re-encoded plan reaching the options plays as PCM,
    /// set up like a PCM plan (no stale S/PDIF format, no forced exclusive mode).
    @Test func reencodedPlanIsSetUpAsPCM() {
        let reencoded = decision(.sdr, .bitstream(format: .ac3, device: "AVR", reencoded: true))
        let p = MPVOptions.decision(reencoded, settings: Settings(), display: nil, device: device())
        #expect(get(p, "audio-spdif") == .string(""))
        #expect(get(p, "audio-exclusive") == .flag(false))
        #expect(get(p, "audio-channels") == .string("7.1"))
        var stereoOnly = Settings()
        stereoOnly.audio.channels = .stereo
        stereoOnly.audio.exclusive = true
        let q = MPVOptions.decision(reencoded, settings: stereoOnly, display: nil, device: device())
        #expect(get(q, "audio-channels") == .string("stereo"))
        #expect(get(q, "audio-exclusive") == .flag(true))
        #expect(get(MPVOptions.decision(reencoded, settings: Settings(), display: nil, device: nil), "audio-channels") == .string("auto-safe"))
    }

    // MARK: - Init options

    @Test func initOptionsNeverLoadScriptsOrUserConfig() {
        let o = MPVOptions.initOptions(extra: [], fontsDir: nil)
        // Every built-in Lua script goes through LuaJIT, which the hardened
        // runtime kills (spike, macOS): all of them stay off, not only `load-scripts`.
        for name in ["load-scripts", "load-stats-overlay", "load-console", "load-auto-profiles", "load-select", "load-commands", "load-positioning", "load-context-menu"] {
            #expect(get(o, name) == "no", "\(name)")
        }
        #expect(get(o, "config") == "no", "the user's mpv.conf is never read")
        #expect(get(o, "osc") == "no")
        #expect(get(o, "ytdl") == "no")
        #expect(!o.contains { $0.0 == "scripts" || $0.0 == "script" || $0.0 == "include" || $0.0 == "config-dir" })
        #expect(get(o, "vo") == "gpu-next")
        #expect(get(o, "gpu-api") == "vulkan")
        #expect(get(o, "gpu-context") == "moltenvk")
        #expect(get(o, "audio-client-name") == "Flick")
    }

    @Test func extraMPVOptionsComeLastSoTheyWin() {
        let extra = [MPVOption(name: "vo", value: "libmpv"), MPVOption(name: "cache", value: "no")]
        let o = MPVOptions.initOptions(extra: extra, fontsDir: URL(filePath: "/app/Fonts"))
        #expect(o.suffix(2).map { "\($0.0)=\($0.1)" } == ["vo=libmpv", "cache=no"])
        #expect(get(o, "vo") == "libmpv")
        #expect(get(o, "cache") == "no")
    }

    /// R-T9-1: extras win, except the safety set, which could bring Lua (or a
    /// config that loads it) back and get the sandboxed app killed.
    @Test func extrasCannotReenableLua() {
        let safe = MPVOptions.initOptions(extra: [], fontsDir: nil)
        let unsafe = [
            "osc=yes", "ytdl=yes", "script=/tmp/x.lua", "scripts=/tmp/a.lua", "include=/tmp/mpv.conf",
            "config=yes", "config-dir=/tmp", "load-scripts=yes", "load-stats-overlay=yes", "load-console=yes",
            "load-auto-profiles=yes", "load-select=yes", "load-commands=yes", "load-positioning=yes",
            "load-context-menu=yes", "load-osd-console=yes", "Load-Scripts=yes",
            // List and negated spellings reach the same options (Task 10 hardening).
            "scripts-append=/tmp/a.lua", "scripts-add=/tmp/a.lua", "scripts-set=/tmp/a.lua", "scripts-pre=/tmp/a.lua",
            "scripts-clr=yes", "scripts-remove=/tmp/a.lua", "scripts-toggle=/tmp/a.lua", "script-add=/tmp/a.lua",
            "no-osc=yes", "no-config=yes", "no-ytdl=yes", "no-load-scripts=yes", "--osc=yes", " Scripts-Append =/tmp/a.lua",
            "include-append=/tmp/mpv.conf", "config-dir-set=/tmp",
        ].map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return MPVOption(name: parts[0], value: parts[1])
        }
        let o = MPVOptions.initOptions(extra: unsafe + [MPVOption(name: "cache", value: "no")], fontsDir: nil)
        #expect(o.count == safe.count + 1)
        #expect(o.last.map { "\($0.0)=\($0.1)" } == "cache=no")
        for option in unsafe {
            #expect(!o.contains { $0 == (option.name, option.value) }, "\(option.name)")
        }
        for name in ["osc", "ytdl", "config", "load-scripts", "load-stats-overlay", "load-console", "load-auto-profiles", "load-select", "load-commands", "load-positioning", "load-context-menu"] {
            #expect(get(o, name) == "no", "\(name)")
        }
        #expect(!o.contains { ["script", "scripts", "include", "config-dir"].contains($0.0) })
    }

    /// The normalisation only widens the safety set: list spellings of other
    /// options still pass.
    @Test func listSpellingsOfOtherOptionsStillPass() {
        let extra = [MPVOption(name: "vf-add", value: "hflip"), MPVOption(name: "no-cache", value: ""), MPVOption(name: "audio-file-paths-append", value: "/x")]
        let o = MPVOptions.initOptions(extra: extra, fontsDir: nil)
        #expect(o.suffix(3).map(\.0) == ["vf-add", "no-cache", "audio-file-paths-append"])
    }

    @Test func fontsDirComesBeforeTheUsersOptions() throws {
        let fonts = URL(filePath: "/app/Fonts")
        let o = MPVOptions.initOptions(extra: [MPVOption(name: "sub-fonts-dir", value: "/user/fonts")], fontsDir: fonts)
        let ours = try #require(o.firstIndex { $0 == ("sub-fonts-dir", "/app/Fonts") })
        let theirs = try #require(o.firstIndex { $0 == ("sub-fonts-dir", "/user/fonts") })
        #expect(ours < theirs)
        #expect(get(o, "sub-fonts-dir") == "/user/fonts")
        #expect(get(MPVOptions.initOptions(extra: [], fontsDir: fonts), "sub-fonts-dir") == "/app/Fonts")
        #expect(get(MPVOptions.initOptions(extra: [], fontsDir: nil), "sub-fonts-dir") == nil)
    }

    // MARK: - Picture in Picture

    /// `PlayerEngine.apply(settings:playing:pip:)`: in PiP the window is small,
    /// so subtitles grow by the desktop's `PIP_SUBTITLE_SCALE`.
    @Test func pipEnlargesSubtitlesByTheDesktopFactor() {
        var s = Settings()
        s.subtitles.scale = 1.5
        #expect(MPVOptions.pipSubtitleScale == 2.2)
        #expect(get(MPVOptions.runtime(s, playing: nil, pip: false), "sub-scale") == .double(1.5))
        #expect(get(MPVOptions.runtime(s, playing: nil, pip: true), "sub-scale") == .double(1.5 * 2.2))
        #expect(get(MPVOptions.runtime(s, playing: nil, pip: true), "volume") == .double(100))
        #expect(get(MPVOptions.runtime(s, playing: stereo, pip: true), "volume") == nil)
        #expect(get(MPVOptions.runtime(s, playing: stereo, pip: true), "sub-scale") == .double(1.5 * 2.2))
    }

    // MARK: Network (R-F-1, R-F-2)

    private func network(_ n: NetworkSettings, _ anchors: URL?) -> [String: MPVNode] {
        Dictionary(MPVOptions.network(n, trustAnchors: anchors).map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
    }

    /// mpv verifies certificates (its default is not to) unless *Allow
    /// invalid certificates* is on; the bundled roots go with verification only.
    @Test func certificatesAreVerifiedUnlessInvalidOnesAreAllowed() {
        let roots = URL(filePath: "/app/Certificates/cacert.pem")
        var n = NetworkSettings()
        #expect(network(n, nil)["tls-verify"] == .flag(true))
        #expect(network(n, nil)["tls-ca-file"] == nil, "macOS: the system's trust settings")
        #expect(network(n, roots)["tls-ca-file"] == .string("/app/Certificates/cacert.pem"))
        n.allowInvalidCertificates = true
        #expect(network(n, roots)["tls-verify"] == .flag(false), "the explicit opt-in")
        #expect(network(n, roots)["tls-ca-file"] == nil)
        #if os(macOS)
        #expect(MPVOptions.trustAnchors(bundled: roots) == nil)
        #else
        #expect(MPVOptions.trustAnchors(bundled: roots) == roots)
        #endif
    }

    /// Only an `http://` proxy (or one without a scheme) reaches mpv; FFmpeg
    /// has no SOCKS or HTTPS proxy. Always set, so a reused engine never
    /// keeps an older one; credentials never show and are masked in logs.
    @Test func onlyHTTPProxiesReachMPV() {
        func proxy(_ p: String?) -> MPVNode? {
            var n = NetworkSettings()
            n.proxy = p
            return network(n, nil)["http-proxy"]
        }
        #expect(proxy(nil) == .string(""))
        #expect(proxy("http://proxy.lan:3128") == .string("http://proxy.lan:3128"))
        #expect(proxy("proxy.lan:3128") == .string("http://proxy.lan:3128"))
        #expect(proxy("socks5://proxy.lan:1080") == .string(""))
        #expect(proxy("https://proxy.lan:443") == .string(""))
        #expect(proxy("http://me:s3cret@proxy.lan:3128") == .string("http://me:s3cret@proxy.lan:3128"))
        #expect(MPVOptions.shownProxy("http://me:s3cret@proxy.lan:3128") == "http://<redacted>@proxy.lan:3128")
        #expect(MPVOptions.shownProxy("http://proxy.lan:3128") == "http://proxy.lan:3128")
        #expect(MPVOptions.proxySecrets("http://me:s3cret@proxy.lan:3128").contains("s3cret"))
        #expect(MPVOptions.proxySecrets("http://proxy.lan:3128").isEmpty)
    }
}
