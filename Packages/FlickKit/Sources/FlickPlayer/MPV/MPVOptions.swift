import Foundation
import FlickCore

/// Translation of a `PlaybackDecision` and the settings into mpv options and
/// properties. Port of `DESK/crates/player/src/options.rs`, plus the init
/// options of `DESK/crates/player/src/engine.rs` and the MPVKit spike's.
///
/// Pure and deterministic: the engine applies the returned lists with
/// `set_property` (right before `loadfile` for the per-file ones), and the
/// Technical Details page shows them.
///
/// Adapted to MPVKit 1.1.0-n9.0.2, whose FFmpeg lacks the `acompressor`,
/// `loudnorm` and `alimiter` filters and the `ac3` encoder (spike, R-T1-1):
/// no chain names them.
public enum MPVOptions {
    /// Ordered `(property, value)` pairs; the last assignment wins.
    public typealias PropertyList = [(name: String, value: MPVNode)]

    /// Subtitle size factor while in Picture in Picture (mpv sizes subtitles by
    /// window height, and that window is about a quarter of the screen wide).
    public static let pipSubtitleScale = 2.2

    /// The platform's closest match to streaming services' subtitle fonts,
    /// for an empty setting. libass resolves families through CoreText on
    /// every Apple platform.
    public static let defaultSubtitleFont = "Helvetica Neue"

    // MARK: - Init options

    /// Options set before `mpv_initialize`, in order: the desktop's, then the
    /// Apple renderer's, then the bundled fonts, then the user's extra options
    /// (last, so they win; the bundled fonts directory comes before them so an
    /// explicit `sub-fonts-dir` wins too).
    ///
    /// Except the safety set (`isProtected`): an extra option named `osc`,
    /// `ytdl`, `script`, `scripts`, `include`, `config`, `config-dir`, or
    /// starting with `load-`, is dropped, under any spelling that reaches it
    /// (`no-osc`, `scripts-append`, `--config`…). Each of them can bring Lua or a
    /// user config (which can load scripts) back, and on macOS a script means
    /// LuaJIT and a SIGKILLed app on every playback.
    ///
    /// Every `load-*=no` is mandatory on macOS: each built-in Lua script runs
    /// through LuaJIT, whose JIT pages the hardened runtime refuses, and the
    /// sandboxed app is SIGKILLed (spike: `load-scripts=no` alone still loads
    /// the stats script). iOS and tvOS builds have no Lua and answer "option
    /// not found" for them, as for `osc` and `ytdl`; the list stays the same
    /// on every platform (the engine tolerates that error), so the guarantee
    /// holds even if a later MPVKit ships Lua there.
    public static func initOptions(extra: [MPVOption], fontsDir: URL?) -> [(String, String)] {
        var options: [(String, String)] = [
            ("vo", "gpu-next"),
            ("idle", "yes"),
            // Keep the last frame at EOF: the UI decides what happens next.
            ("keep-open", "yes"),
            ("osc", "no"),
            ("osd-level", "0"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("input-cursor", "no"),
            ("cursor-autohide", "no"),
            ("terminal", "no"),
            // Deterministic behaviour: ignore the user's global mpv.conf.
            ("config", "no"),
            ("ytdl", "no"),
            ("audio-client-name", "Flick"),
            ("cache", "yes"),
            ("track-auto-selection", "yes"),
            ("stop-screensaver", "yes"),
            // Apple renderer (spike): libplacebo on Vulkan through MoltenVK,
            // drawing into the `CAMetalLayer` passed as `wid`.
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            // No Lua script, ever (see above).
            ("load-scripts", "no"),
            ("load-stats-overlay", "no"),
            ("load-console", "no"),
            ("load-auto-profiles", "no"),
            ("load-select", "no"),
            ("load-commands", "no"),
            ("load-positioning", "no"),
            ("load-context-menu", "no"),
        ]
        if let fontsDir {
            // Fonts shipped with the app (D17), faces CoreText may not have.
            options.append(("sub-fonts-dir", fontsDir.path(percentEncoded: false)))
        }
        options.append(contentsOf: extra.filter { !isProtected($0.name) }.map { ($0.name, $0.value) })
        return options
    }

    /// Init options the user's extra options cannot set (see `initOptions`),
    /// under any spelling that reaches them (see `optionBase`).
    static func isProtected(_ name: String) -> Bool {
        let base = optionBase(name)
        return ["osc", "ytdl", "script", "scripts", "include", "config", "config-dir"].contains(base) || base.hasPrefix("load-")
    }

    /// The option an extra's name sets: trimmed, lowercased, without a
    /// leading `--` or `no-` (mpv's negation), and without a list action
    /// suffix (`-add`, `-append`, `-set`, `-pre`, `-clr`, `-remove`,
    /// `-toggle`), so `scripts-append` and `no-osc` count as `scripts` and `osc`.
    static func optionBase(_ name: String) -> String {
        var n = Substring(name.trimmingCharacters(in: .whitespaces).lowercased())
        if n.hasPrefix("--") { n = n.dropFirst(2) }
        if n.hasPrefix("no-") { n = n.dropFirst(3) }
        for suffix in ["-add", "-append", "-set", "-pre", "-clr", "-remove", "-toggle"] where n.hasSuffix(suffix) {
            n = n.dropLast(suffix.count)
            break
        }
        return String(n)
    }

    // MARK: - Settings

    /// Properties that depend only on settings (applied at engine start and
    /// whenever settings change while nothing plays). `videoHeight`: the
    /// playing title's (`hwdec`), so a change mid-playback keeps its decoder.
    public static func base(_ settings: Settings, videoHeight: Int? = nil) -> PropertyList {
        let v = settings.video
        let sub = settings.subtitles
        var p: PropertyList = [
            ("hwdec", .string(hwdec(settings, videoHeight: videoHeight))),
            ("tone-mapping", .string(v.toneMapping.mpvName)),
            ("hdr-compute-peak", .string(v.hdrPeakDetection ? "auto" : "no")),
            ("deinterlace", .string(deinterlace(v.deinterlace))),
            ("video-sync", .string(v.frameSync == .displayResample ? "display-resample" : "audio")),
            ("interpolation", .flag(v.interpolation && v.frameSync == .displayResample)),
            ("vf", .string(displayFilter(v.maxResolution, videoHeight: videoHeight))),
            ("demuxer-max-bytes", .string("\(settings.network.bufferMib)MiB")),
            ("demuxer-max-back-bytes", .string("\(max(settings.network.bufferMib / 3, 16))MiB")),
            ("volume", .double(Double(settings.audio.volume))),
            // Streaming-service look for plain-text subtitles: a bold sans, a
            // thin crisp black edge, and a faint drop shadow instead of a
            // heavy outline. Sizes are relative to a 720p frame.
            ("sub-font", .string(subtitleFont(sub.fontFamily))),
            ("sub-bold", .flag(sub.bold)),
            ("sub-font-size", .double(40)),
            ("sub-scale", .double(sub.scale)),
            ("sub-color", .string(sub.color)),
            ("sub-border-color", .string("#000000")),
            ("sub-border-size", .double(sub.outline)),
            ("sub-blur", .double(0)),
            ("sub-shadow-offset", .double(1.2)),
            ("sub-shadow-color", .string("#8C000000")),
            ("sub-pos", .int64(Int64(min(sub.position, 150)))),
            ("sub-ass-override", .string(sub.overrideASS ? "force" : "scale")),
        ]
        if sub.backgroundOpacity > 0 {
            let alpha = Int((min(max(sub.backgroundOpacity, 0), 1) * 255).rounded())
            let rgb = String(sub.background.drop(while: { $0 == "#" }))
            p.append(("sub-back-color", .string("#" + String(format: "%02X", alpha) + rgb)))
            p.append(("sub-border-style", .string("background-box")))
        } else {
            p.append(("sub-border-style", .string("outline-and-shadow")))
        }
        p.append(("af", .string(audioFilters(settings))))
        return p
    }

    /// Settings-only properties to apply while a title plays. The session owns
    /// two of them: the volume (the listener's, set from the player; the
    /// settings value is where the next engine starts) and the audio filters,
    /// which follow the playing decision so a bitstream is never filtered.
    public static func live(_ settings: Settings, playing: AudioOutputPlan, videoHeight: Int? = nil) -> PropertyList {
        base(settings, videoHeight: videoHeight)
            .filter { $0.name != "volume" }
            .map { $0.name == "af" ? ($0.name, .string(audioFilter(for: playing, settings: settings))) : $0 }
    }

    /// What `PlayerEngine.apply(settings:playing:pip:)` sets on mpv: `base`
    /// when nothing plays, `live` otherwise, with subtitles enlarged by
    /// `pipSubtitleScale` in Picture in Picture.
    public static func runtime(_ settings: Settings, playing: AudioOutputPlan?, pip: Bool, videoHeight: Int? = nil) -> PropertyList {
        let props = playing.map { live(settings, playing: $0, videoHeight: videoHeight) } ?? base(settings, videoHeight: videoHeight)
        guard pip else { return props }
        return props.map { prop in
            if prop.name == "sub-scale", case .double(let v) = prop.value { (prop.name, .double(v * pipSubtitleScale)) } else { prop }
        }
    }

    // MARK: - Per file

    /// Per-file properties derived from the decision.
    ///
    /// The display limit's pair (`hwdec`, `vf`) is repeated here so a file
    /// never opens with the `scale` filter on zero-copy VideoToolbox frames:
    /// mpv would drop the filter (spike) and show the picture full size.
    /// `videoHeight`: the source's, when known (`limits`).
    public static func decision(_ decision: PlaybackDecision, settings: Settings, display: DisplayCapabilities?, device: AudioDevice?, videoHeight: Int? = nil) -> PropertyList {
        var p: PropertyList = []

        // Audio device and passthrough.
        p.append(("audio-device", .string(device?.mpvName ?? "auto")))
        switch decision.audio {
        case .bitstream(_, _, reencoded: true):
            // Defensive: this build has no `ac3` encoder, so a re-encoded plan
            // (which the decision engine no longer makes, `MPVAbilities.ac3Encoder`)
            // plays as decoded PCM, set up like a PCM plan on this device.
            p.append(("audio-spdif", .string("")))
            p.append(("audio-exclusive", .flag(settings.audio.exclusive)))
            let channels = settings.audio.channels.channels ?? device?.channels
            p.append(("audio-channels", .string(channels.map { channelLayout(max($0, 1)) } ?? "auto-safe")))
            p.append(("af", .string(audioFilter(for: decision.audio, settings: settings))))
        case .bitstream(let format, _, reencoded: false):
            // Only the chosen format: never let mpv try a format the probe
            // did not validate (mpv does not fall back to PCM on refusal).
            p.append(("audio-spdif", .string(format.mpvName)))
            p.append(("audio-exclusive", .flag(true)))
            p.append(("af", .string(audioFilter(for: decision.audio, settings: settings))))
        case .pcm(_, let outputChannels, _, _):
            p.append(("audio-spdif", .string("")))
            p.append(("audio-exclusive", .flag(settings.audio.exclusive)))
            p.append(("audio-channels", .string(channelLayout(outputChannels))))
            p.append(("af", .string(audioFilter(for: decision.audio, settings: settings))))
        case .serverDetermined, .none:
            p.append(("audio-spdif", .string("")))
            p.append(("audio-channels", .string("auto-safe")))
        }

        // Display limit and its decoder (see above).
        p.append(("hwdec", .string(hwdec(settings, videoHeight: videoHeight))))
        p.append(("vf", .string(displayFilter(settings.video.maxResolution, videoHeight: videoHeight))))

        // Colour pipeline.
        p.append(contentsOf: videoTarget(decision.video, display: display))
        return p
    }

    // MARK: - Network (R-F-1, R-F-2)

    /// The network policy of a load, set with its per-file properties (the
    /// auth headers travel on the same connection).
    ///
    /// - `tls-verify`: mpv (FFmpeg over GnuTLS in MPVKit 1.1.0-n9.0.2)
    ///   checks the server's certificate and host name before it sends the
    ///   auth headers, as `HTTPClient` does; mpv's own default is `no`. Only
    ///   *Allow invalid certificates*, the explicit opt-in, turns it off.
    /// - `tls-ca-file`: the roots to verify against (`trustAnchors`), where
    ///   GnuTLS cannot read the system's (iOS, tvOS). On macOS it reads the
    ///   system's trust settings itself (`nil` here).
    /// - `http-proxy`: an `http://` proxy of the settings (or one without a
    ///   scheme, `http` as `HTTPClient` reads it); FFmpeg tunnels HTTPS
    ///   through it with `CONNECT`. FFmpeg has no SOCKS or HTTPS proxy, so
    ///   with those mpv connects directly (adapted). Always set, empty when
    ///   there is none, so a reused engine never keeps an older one.
    ///
    /// `timeoutSecs` is not applied: it is the API's *Request timeout*
    /// (5–60 s), and FFmpeg's `timeout` bounds every read of the stream, so a
    /// short one would cut a server transcode that takes a while to start
    /// (mpv keeps its 60 s, as on the desktop).
    public static func network(_ network: NetworkSettings, trustAnchors: URL?) -> PropertyList {
        let verify = !network.allowInvalidCertificates
        var p: PropertyList = [("tls-verify", .flag(verify))]
        if verify, let trustAnchors {
            p.append(("tls-ca-file", .string(trustAnchors.path(percentEncoded: false))))
        }
        p.append(("http-proxy", .string(httpProxy(network.proxy) ?? "")))
        return p
    }

    /// The roots mpv verifies against on this platform, from the bundled
    /// ones (`bundled`: Mozilla's, curl's `cacert.pem`, MPL-2.0, shipped by
    /// FlickUI): used on iOS and tvOS, whose GnuTLS build has no system trust
    /// store; `nil` on macOS, where GnuTLS reads the system's trust settings
    /// (certificates the person trusted in Keychain Access included).
    public static func trustAnchors(bundled: URL?) -> URL? {
        #if os(macOS)
        nil
        #else
        bundled
        #endif
    }

    /// The proxy for mpv: an `http://` URL (`host:port` without a scheme
    /// counts as one), else `nil`.
    static func httpProxy(_ proxy: String?) -> String? {
        guard let proxy = proxy?.trimmingCharacters(in: .whitespaces), !proxy.isEmpty else { return nil }
        let text = proxy.contains("://") ? proxy : "http://\(proxy)"
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "http", let host = parts.host, !host.isEmpty else { return nil }
        return text
    }

    /// `http-proxy` as Technical Details shows it: without its credentials.
    static func shownProxy(_ value: String) -> String {
        guard var parts = URLComponents(string: value), parts.user != nil || parts.password != nil else { return value }
        parts.user = nil
        parts.password = nil
        return (parts.string ?? "").replacingOccurrences(of: "://", with: "://<redacted>@")
    }

    /// What to mask in mpv's log lines for a proxy: its credentials.
    static func proxySecrets(_ proxy: String?) -> [String] {
        guard let value = httpProxy(proxy), let parts = URLComponents(string: value) else { return [] }
        return [parts.percentEncodedPassword, parts.percentEncodedUser, parts.password, parts.user].compactMap { $0 }.filter { !$0.isEmpty }
    }

    /// Swapchain colourspace. HDR passthrough is signalled explicitly from our
    /// display probe (`target-colorspace-hint`), with the display's peak.
    public static func videoTarget(_ plan: VideoOutputPlan, display: DisplayCapabilities?) -> PropertyList {
        var hdrDisplayPeak: Double?
        if case .active(let maxLuminance, _, _)? = display?.hdr {
            hdrDisplayPeak = maxLuminance ?? 1000
        }
        let passthrough: Bool
        switch plan {
        case .hdrPassthrough: passthrough = true
        case .dolbyVisionReshape(let output): passthrough = output.contains("HDR")
        default: passthrough = false
        }
        if passthrough, let peak = hdrDisplayPeak {
            return [
                ("target-colorspace-hint", .string("yes")),
                ("target-prim", .string("bt.2020")),
                ("target-trc", .string("pq")),
                ("target-peak", .double(peak)),
            ]
        }
        // SDR output (tone-mapped if needed). "no" keeps an SDR swapchain even
        // on a display in HDR mode.
        return [
            ("target-colorspace-hint", .string("no")),
            ("target-prim", .string("auto")),
            ("target-trc", .string("auto")),
            ("target-peak", .string("auto")),
        ]
    }

    // MARK: - Audio filters

    /// The `af` chain for an audio plan. An untouched bitstream cannot be
    /// filtered (no boost). The desktop ends a re-encoded bitstream with the
    /// AC3 encoder (`lavcac3enc`); this build has no `ac3` encoder, so the
    /// encoder is never emitted and a re-encoded plan gets the PCM chain. The
    /// decision engine does not plan the re-encode without the encoder
    /// (`MPVAbilities.ac3Encoder`), so such a plan only comes from elsewhere.
    public static func audioFilter(for plan: AudioOutputPlan, settings: Settings) -> String {
        switch plan {
        case .bitstream(_, _, reencoded: false): ""
        case .bitstream(_, _, reencoded: true), .pcm, .serverDetermined, .none: audioFilters(settings)
        }
    }

    /// Audio filter chain for decoded audio: the optional boost.
    ///
    /// `settings.audio.normalization` is ignored: the desktop's Night mode
    /// (`acompressor`) and Loudness (`loudnorm`) filters are missing from this
    /// MPVKit build, and a chain naming one fails as a whole.
    private static func audioFilters(_ settings: Settings) -> String {
        volumeBoost(settings) ?? ""
    }

    /// The boost's gain. The desktop follows it with `alimiter` to hold loud
    /// scenes under full scale; this build has no `alimiter`, so the gain
    /// stands alone (it can clip at high settings).
    private static func volumeBoost(_ settings: Settings) -> String? {
        let a = settings.audio
        guard a.volumeBoost, a.volumeBoostPercent > 100 else { return nil }
        let gainDB = 20 * log10(Double(min(a.volumeBoostPercent, 300)) / 100)
        return "lavfi=[volume=\(String(format: "%.2f", gainDB))dB]"
    }

    // MARK: - Helpers

    /// mpv's `hwdec` for the settings. A display limit needs the frames in
    /// system memory: a filter cannot take a hardware surface (mpv then drops
    /// the filter and the picture stays full size), so decoding copies the
    /// frames back while a limit is on.
    ///
    /// The desktop's `auto-safe` / `auto-copy-safe` become `videotoolbox` /
    /// `videotoolbox-copy`: on Apple, the automatic modes try Vulkan video
    /// decoding first (unsupported by MoltenVK, two errors logged per file)
    /// and then settle on VideoToolbox anyway (spike: `hwdec-current` =
    /// `videotoolbox`, `videotoolbox-copy`). mpv still falls back to the CPU
    /// when VideoToolbox refuses a stream, which `Reconcile.hwdec` reports.
    static func hwdec(_ settings: Settings, videoHeight: Int? = nil) -> String {
        switch settings.video.hardwareDecoding {
        case .off: "no"
        case .auto: limits(settings.video.maxResolution, videoHeight: videoHeight) ? "videotoolbox-copy" : "videotoolbox"
        }
    }

    /// Client-side display limit: a picture taller than `maxHeight` is scaled
    /// down before it reaches the GPU. Empty (no filter) when it does not apply.
    static func displayFilter(_ maxHeight: Int, videoHeight: Int? = nil) -> String {
        limits(maxHeight, videoHeight: videoHeight) ? "lavfi=[scale=w=-2:h='min(ih,\(maxHeight))']" : ""
    }

    /// The display limit has something to do: below the top setting, unless
    /// the source (`videoHeight`, when known) is no taller than it, where the
    /// filter would only copy the frames back unchanged.
    static func limits(_ maxHeight: Int, videoHeight: Int?) -> Bool {
        guard maxHeight < 2160 else { return false }
        guard let videoHeight, videoHeight > 0 else { return true }
        return videoHeight > maxHeight
    }

    static func subtitleFont(_ family: String) -> String {
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultSubtitleFont : trimmed
    }

    private static func deinterlace(_ d: Deinterlace) -> String {
        switch d {
        case .auto: "auto"
        case .on: "yes"
        case .off: "no"
        }
    }

    private static func channelLayout(_ channels: Int) -> String {
        switch channels {
        case 1: "mono"
        case 2: "stereo"
        case 3: "2.1"
        case 4: "quad"
        case 5: "5.0"
        case 6: "5.1"
        case 7: "6.1"
        case 8: "7.1"
        default: "auto-safe"
        }
    }
}
