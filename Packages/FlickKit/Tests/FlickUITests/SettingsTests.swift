import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickCatalog
import FlickCapabilities
import FlickPlayback
import FlickTestSupport
import Synchronization
@testable import FlickPlayer
@testable import FlickUI

@MainActor @Suite struct SettingsTests {
    private func paths() -> Paths {
        Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("flick-settings-\(UUID().uuidString)"))
    }

    @Test func changingASettingPersistsIt() throws {
        let paths = paths()
        let app = try AppModel(paths: paths, secrets: MemoryBackend())
        app.settings.appearance.blur = false
        app.settings.notifications.serverOffline = false
        let reloaded = try Store(paths: paths).loadSettings()
        #expect(reloaded.appearance.blur == false)
        #expect(reloaded.notifications.serverOffline == false)
        // A new model over the same files starts from what was saved.
        #expect(try AppModel(paths: paths, secrets: MemoryBackend()).settings.appearance.blur == false)
    }

    /// The sections of chantiers 1 to 4 so far, in the desktop's order
    /// (Metadata and Profiles after Servers, Controls after Network & Cache);
    /// the later chantiers' sections are absent.
    @Test func laterChantiersSectionsAreAbsent() {
        let ids = SettingsSection.allCases.map(\.rawValue)
        #expect(ids == ["general", "appearance", "playback", "audio", "video", "subtitles", "servers", "metadata", "profiles", "network", "controls", "privacy", "advanced"])
        #expect(SettingsSection.video.title == "Video & HDR")
        #expect(SettingsSection.controls.title == "Controls")
        #expect(SettingsSection(param: "profiles") == .profiles)
        #expect(SettingsSection(param: "metadata") == .metadata)
        for later in ["flickserver", "updates"] {
            #expect(SettingsSection(param: later) == nil)
        }
    }

    /// Advanced ends with the Diagnostics group: Log detail writes the
    /// desktop's `info` / `debug` / `trace`, and Open diagnostics is a drill-down of Settings.
    @Test func advancedEndsWithDiagnostics() {
        #expect(DiagnosticsRows.levels.map(\.value) == ["info", "debug", "trace"])
        #expect(DiagnosticsRows.levels.map(\.label) == ["Normal", "Detailed", "Everything"])
        #expect(FlickCore.Settings().advanced.logLevel == "info")
    }

    /// "Your Preferences" (`?personal=1`): only the sections saved per
    /// profile, as the desktop's `PERSONAL`.
    @Test func yourPreferencesListOnlyThePersonalSections() {
        #expect(SettingsSection.shown(personal: true) == [.appearance, .playback, .subtitles])
        #if os(macOS)
        #expect(SettingsSection.shown(personal: false) == SettingsSection.allCases)
        #endif
        #expect(SettingsView.title(personal: true) == "Your Preferences")
        #expect(SettingsView.title(personal: false) == "Settings")
        #expect(SettingsView.note(personal: false) == nil)
        #if os(macOS)
        #expect(SettingsView.note(personal: true) == "Saved for the current profile only. Some rows here are shared by everyone on this computer.")
        #else
        #expect(SettingsView.note(personal: true) == "Saved for the current profile only. Some rows here are shared by everyone on this device.")
        #endif
        #expect(NavItems.section(for: .settings(section: "playback", personal: true)) == "settings")
    }

    @Test func movedSectionsLandOnTheirNewHome() {
        #expect(SettingsSection(param: "hdr") == .video)
        #expect(SettingsSection(param: "cache") == .network)
        #expect(SettingsSection(param: "notifications") == .privacy)
        #expect(SettingsSection(param: "performance") == .appearance)
        #expect(SettingsSection(param: "keyboard") == .controls)
        #expect(SettingsSection(param: "controller") == .controls)
        #expect(SettingsSection(param: "servers") == .servers)
        #expect(SettingsSection(param: nil) == nil)
    }

    @Test func clearingTheArtworkCacheReportsWhatItFreed() async throws {
        let app = try AppModel(paths: paths(), secrets: MemoryBackend())
        try await app.imageCache.put("k", data: Data(count: 4096))
        let freed = await app.clearArtworkCache()
        #expect(freed == 4096)
        #expect(await app.imageCache.sizeBytes() == 0)
    }

    @Test func changingNetworkSettingsReachesTheRegistry() async throws {
        let app = try AppModel(paths: paths(), secrets: MemoryBackend())
        app.settings.network.timeoutSecs = 33
        app.settings.network.concurrentRequests = 3
        await app.settingsSettled()
        #expect(app.registry.httpConfiguration.timeoutIntervalForRequest == 33)
        #expect(app.registry.httpConfiguration.httpMaximumConnectionsPerHost == 3)
    }

    /// Dragging a slider changes the value at every step: the servers are
    /// reconnected once, after the last one.
    @Test func networkSettingsApplyOnceAfterTheLastChange() async throws {
        let paths = paths()
        let server = FakeProvider.makeDescriptor(name: "Seoflix")
        try Store(paths: paths).saveServers([server])
        let secrets = MemoryBackend()
        try Secrets.storeToken("t", for: server.id, in: secrets)
        let builds = Mutex<[TimeInterval]>([])
        let app = try AppModel(paths: paths, secrets: secrets, makeProvider: { d, _, http in
            builds.withLock { $0.append(http.configuration.timeoutIntervalForRequest) }
            return FakeProvider(descriptor: d)
        })
        await app.start()
        #expect(builds.withLock { $0.count } == 1)
        for secs in 5...60 { app.settings.network.timeoutSecs = secs }
        #expect(try Store(paths: paths).loadSettings().network.timeoutSecs == 60, "every step is saved")
        await app.settingsSettled()
        #expect(builds.withLock { $0 } == [TimeInterval(NetworkSettings().timeoutSecs), 60], "one reconnection, with the last value")
    }

    @Test func rejectedNetworkSettingsRevertToTheAppliedPolicy() async throws {
        let paths = paths()
        let app = try AppModel(paths: paths, secrets: MemoryBackend())
        app.settings.network.allowInvalidCertificates = true
        await app.settingsSettled()
        let before = app.registry.httpConfiguration.timeoutIntervalForRequest

        // A bad proxy together with certificates turned off: the old client still trusts them.
        var bad = app.settings.network
        bad.proxy = "ftp://nowhere"
        bad.allowInvalidCertificates = false
        bad.timeoutSecs = 44
        app.settings.network = bad
        await app.settingsSettled()

        #expect(app.settings.network.allowInvalidCertificates == true, "the UI shows the policy the client really has")
        #expect(app.settings.network.proxy == nil)
        #expect(app.settings.network.timeoutSecs == NetworkSettings().timeoutSecs)
        #expect(app.registry.httpConfiguration.timeoutIntervalForRequest == before, "client unchanged")
        #expect(try Store(paths: paths).loadSettings().network.allowInvalidCertificates == true, "the reverted value is what is saved")
    }

    // MARK: Playback, Audio, Video & HDR, Subtitles (task 19)

    /// Port of `LanguageDefaults`: the subtitle row maps onto the engine's
    /// modes. A language with *Only when audio differs* is `smart`, without
    /// it `always`; choosing another language keeps that choice.
    @Test func subtitleLanguageMapsOntoTheEngineModes() {
        var s = SubtitleSettings()
        #expect(s.mode == .smart && s.languages.isEmpty)
        #expect(LanguageDefaults.subtitleValue(s) == "forced", "smart without a language reads as Forced only")
        #expect(!LanguageDefaults.hasLanguage(s))

        LanguageDefaults.choose("fr", in: &s)
        #expect(s.mode == .smart)
        #expect(s.languages == ["fr"])
        #expect(LanguageDefaults.subtitleValue(s) == "fr")
        #expect(LanguageDefaults.onlyWhenAudioDiffers(s))

        LanguageDefaults.setOnlyWhenAudioDiffers(false, in: &s)
        #expect(s.mode == .always)
        #expect(!LanguageDefaults.onlyWhenAudioDiffers(s))
        LanguageDefaults.choose("de", in: &s)
        #expect(s.mode == .always, "another language keeps the choice")
        #expect(s.languages == ["de"])

        LanguageDefaults.choose("forced", in: &s)
        #expect(s.mode == .forcedOnly)
        #expect(LanguageDefaults.subtitleValue(s) == "forced")
        #expect(!LanguageDefaults.hasLanguage(s))
        LanguageDefaults.choose("de", in: &s)
        #expect(s.mode == .smart, "on by default again")

        LanguageDefaults.choose("off", in: &s)
        #expect(s.mode == .off)
        #expect(LanguageDefaults.subtitleValue(s) == "off")
        #expect(!LanguageDefaults.onlyWhenAudioDiffers(s))

        // Default audio: "" is the original language.
        var p = PlaybackSettings()
        #expect(LanguageDefaults.audioValue(p) == "")
        LanguageDefaults.chooseAudio("ja", in: &p)
        #expect(p.preferredAudioLanguages == ["ja"])
        LanguageDefaults.chooseAudio("", in: &p)
        #expect(p.preferredAudioLanguages.isEmpty)

        // The eleven languages, each named in its own language.
        #expect(LanguageDefaults.codes == ["fr", "en", "de", "es", "it", "pt", "nl", "ru", "ja", "ko", "zh"])
        #expect(LanguageDefaults.nativeName("fr") == "Français")
        #expect(LanguageDefaults.nativeName("de") == "Deutsch")
        #expect(LanguageDefaults.nativeName("ja") == "日本語")
    }

    /// A settings change while a title plays reaches the real session's
    /// engine at once (`PlayerSession.applySettings`), as the desktop's
    /// `settings_set` calls `apply_settings`.
    @Test func playbackSettingsApplyToThePlayingSessionLive() async throws {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "film")
        let source = MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 24, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: item, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/film.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/film.mkv?api_key=x")!)
            $0.item = MediaItem(id: item, kind: .movie, title: "Film")
        }
        let display = DisplayCapabilities(id: "1", name: "Display", isPrimary: true, width: 1920, height: 1080, hdr: .unsupported)
        let speakers = AudioDevice(id: "spk", name: "Speakers", connection: .builtin, channels: 2, passthrough: .notSupportedByPlatform(reason: "test"))
        let report = CapabilityReport(
            system: SystemCapabilities(os: .macOS, osVersion: "test", arch: "arm64", cpuThreads: 8), displays: [display],
            audio: AudioCapabilities(devices: [speakers], defaultDevice: "spk"),
            video: VideoCapabilities(hardwareDecoders: [HardwareDecoder(codec: .h264, profile: "test", maxBitDepth: 8, api: "videotoolbox")], hardwareProbeOK: true, softwareCodecs: Probes.softwareVideoCodecs),
            probedAt: Date(timeIntervalSince1970: 0)
        )
        let engines = ScriptedEngines()
        let app = try AppModel(
            paths: paths(), secrets: MemoryBackend(), capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in PlayerSession(engines: engines, capabilities: app.capabilities, catalog: app.catalog, audioSession: SilentAudioSession()) }
        )
        try await app.player.play(PlayRequest(item: item), provider: provider, settings: app.settings, displayID: "1")
        let engine = try #require(engines.made.last)
        engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart)
        for _ in 0..<2000 where app.player.snapshot.phase != .playing { await Task.yield() }
        #expect(app.player.snapshot.phase == .playing)

        let before = engine.applies.count
        app.settings.subtitles.scale = 1.4
        #expect(engine.applies.count == before + 1, "applied at once, no reload")
        #expect(engine.applies.last?.subtitles.scale == 1.4)
        app.settings.video.toneMapping = .hable
        #expect(engine.applies.last?.video.toneMapping == .hable)
        app.settings.network.bufferMib = 512
        #expect(engine.applies.last?.network.bufferMib == 512, "mpv's demuxer-max-bytes")
        #expect(engine.loads.count == 1, "nothing was reloaded")
        // The same value again changes nothing.
        let count = engine.applies.count
        app.settings.subtitles.scale = 1.4
        #expect(engine.applies.count == count)
    }

    /// D12: tvOS shows *Match frame rate and dynamic range* where the other
    /// platforms show *Frame synchronisation* and *Motion smoothing*.
    @Test func tvOSShowsMatchDisplayInsteadOfFrameSync() {
        #expect(VideoRows.rows(for: .tvOS) == [.hardwareDecoding, .deinterlacing, .displayResolution, .matchDisplay])
        for os in [OSKind.macOS, .iOS] {
            #expect(VideoRows.rows(for: os) == [.hardwareDecoding, .deinterlacing, .displayResolution, .frameSync, .motionSmoothing])
        }
    }

    /// DTS and *Re-encode surround to Dolby Digital* need mpv's `coreaudio`
    /// output: macOS only. *Device* and *Exclusive mode* too. The re-encode
    /// and *Volume levelling* are not in this build (R-T1-1).
    @Test func dtsPassthroughIsMacOnly() {
        #expect(AudioRows.passthroughRows(for: .macOS) == [.enable, .format(.ac3), .format(.eac3), .format(.dts), .reencode])
        for os in [OSKind.iOS, .tvOS] {
            #expect(AudioRows.outputRows(for: os) == [.channels, .volume, .volumeBoost, .boost, .levelling])
        }
        #expect(AudioRows.outputRows(for: .macOS) == [.device, .channels, .volume, .volumeBoost, .boost, .levelling, .exclusive])
        #expect(!AudioRows.levellingAvailable && !AudioRows.reencodeAvailable)
        var audio = AudioSettings()
        AudioRows.setReencode(true, in: &audio)
        #expect(!audio.ac3Reencode, "cannot be turned on in this build")
        #expect(AudioRows.formatName(.eac3) == "Dolby Digital Plus (E-AC3, incl. Atmos)")
    }

    /// No Apple TV or iPhone app can bitstream: iOS shows no passthrough
    /// group, tvOS a read-only receiver note, the Mac the desktop's rows.
    @Test func passthroughGroupByPlatform() {
        #expect(AudioRows.passthroughRows(for: .iOS).isEmpty)
        #expect(AudioRows.passthroughRows(for: .tvOS) == [.receiverNote])
        #expect(AudioRows.passthroughRows(for: .macOS) == [.enable, .format(.ac3), .format(.eac3), .format(.dts), .reencode])
        #expect(AudioRows.passthroughTitle(for: .tvOS) == "Home cinema receiver")
        #expect(AudioRows.passthroughTitle(for: .macOS) == "Passthrough to an AV receiver")
        let route = AudioDevice(id: "hdmi", name: "Living room AVR", connection: .hdmi, channels: 8, passthrough: .probed(formats: []))
        #expect(ReceiverNote.status(for: route) == "Living room AVR: up to 8 channels")
        #expect(ReceiverNote.status(for: nil) == nil)
    }

    /// `SubtitlePreview`: a 21:9 frame measured in units of a 720-line
    /// picture; the text follows *Size* and *Position* at once.
    @Test func subtitlePreviewFollowsSizeAndPosition() {
        let base = SubtitlePreview.Metrics(width: 2100, scale: 1, position: 100, outline: 1.6)
        #expect(base.height == 900)
        #expect(abs(base.unit(720) - 900) < 0.001)
        #expect(abs(base.fontSize - 900 * 40 / 1.15 / 720) < 0.001)
        #expect(abs(base.bottom - 900 * 22 / 720) < 0.001)
        let bigger = SubtitlePreview.Metrics(width: 2100, scale: 2, position: 80, outline: 1.6)
        #expect(abs(bigger.fontSize - 2 * base.fontSize) < 0.001)
        #expect(abs(bigger.bottom - (900 * 0.2 + 900 * 22 / 720)) < 0.001)
    }

    /// D17: the four bundled fonts ship in one folder (mpv's `sub-fonts-dir`)
    /// with their licences; iOS and tvOS offer them and Helvetica Neue.
    @Test func bundledSubtitleFontsShipAndAreOffered() throws {
        let dir = try #require(SubtitleFonts.directory)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))
        for family in SubtitleFonts.bundled {
            #expect(files.contains("\(family)-Regular.ttf") && files.contains("\(family)-Bold.ttf"), "\(family)")
            #expect(files.contains("OFL-\(family.lowercased()).txt"), "\(family) licence")
        }
        #expect(SubtitleFonts.bundled == ["Inter", "Roboto", "Montserrat", "Poppins"])
        let phone = SubtitleFonts.families(os: .iOS, installed: [])
        #expect(phone == ["Inter", "Roboto", "Montserrat", "Poppins", "Helvetica Neue"])
        let mac = SubtitleFonts.families(os: .macOS, installed: ["Arial", "Helvetica Neue", "Comic Sans MS", "Inter"])
        #expect(mac == ["Inter", "Roboto", "Montserrat", "Poppins", "Arial", "Helvetica Neue"])
        let options = SubtitleFonts.options(families: phone, current: "Futura")
        #expect(options.first?.value == "" && options.first?.label == "Automatic (Helvetica Neue)")
        #expect(options.map(\.value) == ["", "Inter", "Roboto", "Montserrat", "Poppins", "Futura"], "the default once; a typed family stays")
    }

    /// R-F-1: the root certificates mpv verifies servers against on iOS
    /// and tvOS ship with the app, and the Licences screen lists them.
    @Test func theBundledRootCertificatesShipWithTheirLicence() throws {
        let url = try #require(TrustAnchors.bundled)
        let pem = try String(contentsOf: url, encoding: .utf8)
        #expect(pem.components(separatedBy: "-----BEGIN CERTIFICATE-----").count > 100)
        #expect(pem.contains("Mozilla"))
        let entry = try #require(LicensesView.entries.first { $0.title == "Mozilla CA certificates" })
        #expect(entry.note.hasPrefix("MPL-2.0"))
    }

    /// Every licence listed has its text in the bundle, and no bundled file
    /// name says GPL (the LGPL-only check over Flick.app).
    @Test func everyLicenceTextIsBundled() {
        for entry in LicensesView.entries {
            if let file = entry.file {
                #expect(LicensesView.load(file) != nil, "\(entry.title)")
                #expect(!file.contains("GPL"), "\(file)")
            } else {
                #expect(entry.source != nil, "\(entry.title): no text, so a source")
            }
        }
        #expect(LicensesView.entries.map(\.title).contains("MPVKit"))
    }

    /// `TmdbSettings.tsx`: the key is checked with TMDB before it is kept; a
    /// refusal says so with its code and keeps nothing; a saved key clears the
    /// field and says "TMDB connected"; removing it goes back to the field.
    @Test func metadataSectionChecksTheKeyBeforeSavingIt() async throws {
        let v3 = "0123456789abcdef0123456789abcdef"
        let base = URL(string: "http://tmdb.test/3/")!
        let backend = MemoryBackend()
        let cache = try MetadataCache(path: nil)
        func service(_ status: Int) -> PeopleService {
            PeopleService(catalog: Catalog(cache: cache, ttlSecs: 60), cache: cache,
                          http: .stubbed { _ in (status, ["Content-Type": "application/json"], Data("{}".utf8)) },
                          secrets: backend, tmdbBase: base)
        }
        var toasts: [String] = []

        let refused = MetadataSettingsModel(people: service(401), toast: { toasts.append($0) })
        #expect(!refused.canSave, "nothing typed yet")
        refused.key = "   "
        #expect(!refused.canSave)
        refused.key = v3
        #expect(refused.canSave)
        await refused.save()
        let message = try #require(refused.error)
        #expect(message.hasPrefix("The key was refused by TMDB. (FLK-"), "\(message)")
        #expect(!refused.connected)
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == nil, "a refused key is never stored")
        #expect(toasts.isEmpty)

        let accepted = MetadataSettingsModel(people: service(200), toast: { toasts.append($0) })
        accepted.key = "  \(v3)\n"
        await accepted.save()
        #expect(accepted.error == nil)
        #expect(accepted.connected)
        #expect(accepted.key == "", "the field is emptied")
        #expect(toasts == ["TMDB connected"])
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == v3)

        accepted.remove()
        #expect(!accepted.connected)
        #expect(try Secrets.load(key: "tmdb-key", in: backend) == nil)
    }
}
