import Testing
import Foundation
import FlickCore
import FlickPlayer
@testable import FlickUI

// `PlayerMenu`: the rows and labels of `DESK/ui/src/features/player/PlayerMenu.tsx`.
@Suite struct PlayerMenuTests {
    private static let en = Locale(identifier: "en_US")

    private static func decision(audio: AudioOutputPlan = .pcm(sourceChannels: 6, outputChannels: 2, downmix: true, spatialLost: false), engine: EngineKind = .mpv) -> PlaybackDecision {
        PlaybackDecision(label: .directPlay, sourceID: "src", delivery: .direct, video: .sdr, audio: audio, subtitles: .none, engine: engine)
    }

    private static let tracks = [
        Track(kind: .video, engineID: 1, streamIndex: 0, codec: "hevc", selected: true, width: 3840, height: 2160),
        Track(kind: .audio, engineID: 1, streamIndex: 1, title: "Surround", language: "eng", codec: "eac3", channels: 6, selected: true),
        Track(kind: .audio, engineID: 2, streamIndex: 2, language: "fre", codec: "aac", channels: 2),
        Track(kind: .sub, engineID: 1, streamIndex: 3, language: "eng", codec: "subrip", forced: true),
    ]

    /// Audio (with the boost), Subtitles ("Off"), Video only with several
    /// video tracks, Display resolution, Network limit, Playback Info (the
    /// strategy's title): in this order, with the desktop's values.
    @Test func menuRowsMatchTheDesktop() {
        var settings = Settings()
        settings.audio.volumeBoost = true
        settings.audio.volumeBoostPercent = 150
        settings.playback.maxBitrate = 20_000_000
        settings.video.maxResolution = 1080

        let rows = PlayerMenu.rows(tracks: Self.tracks, decision: Self.decision(), settings: settings, locale: Self.en)
        #expect(rows.map(\.page) == [.audio, .subtitles, .resolution, .quality, .info])
        #expect(rows.map(\.label) == ["Audio", "Subtitles", "Display resolution", "Network limit", "Playback Info"])
        #expect(rows.map(\.value) == ["English — Surround · 150 %", "Off", "1080p", "20 Mb/s (1080p high)", "Direct Play"])

        // Video shows with two video tracks; its value is the track's detail.
        let twoVideos = Self.tracks + [Track(kind: .video, engineID: 2, streamIndex: 4, codec: "h264", width: 1920, height: 1080)]
        let withVideo = PlayerMenu.rows(tracks: twoVideos, decision: Self.decision(), settings: settings, locale: Self.en)
        #expect(withVideo.map(\.page) == [.audio, .subtitles, .video, .resolution, .quality, .info])
        #expect(withVideo[2].label == "Video")
        #expect(withVideo[2].value == "HEVC · 3840×2160")

        // No boost while the receiver decodes, nor on the system player (D14);
        // nothing known yet: "—" and empty values; the limit at the top is Maximum.
        let bitstream = PlayerMenu.rows(tracks: Self.tracks, decision: Self.decision(audio: .bitstream(format: .eac3, device: "AVR", reencoded: false)), settings: settings, locale: Self.en)
        #expect(bitstream[0].value == "English — Surround")
        let native = PlayerMenu.rows(tracks: Self.tracks, decision: Self.decision(engine: .native), settings: settings, locale: Self.en)
        #expect(native[0].value == "English — Surround")
        let empty = PlayerMenu.rows(tracks: [], decision: nil, settings: Settings(), locale: Self.en)
        #expect(empty.map(\.value) == ["—", "Off", "4K", "Original", ""])

        // The server's subtitle streams: the one the session plays names the row.
        let source = MediaSource(id: "src", subtitles: [
            SubtitleStream(index: 3, format: .srt, language: "eng"),
            SubtitleStream(index: 5, format: .pgs, language: "fre", title: "Full", hearingImpaired: true),
        ])
        let sub = PlayerMenu.rows(tracks: Self.tracks, decision: Self.decision(), settings: settings, source: source, subtitle: 5, locale: Self.en)
        #expect(sub[1].value == "French — Full")
        let off = PlayerMenu.rows(tracks: Self.tracks, decision: Self.decision(), settings: settings, source: source, subtitle: nil, locale: Self.en)
        #expect(off[1].value == "Off")
    }

    /// `trackLabel`: the language in full, the title, then codec, channels,
    /// size, Forced, SDH and External; "Track n" when nothing names it.
    @Test func playerMenuTrackLabelsFollowTheDesktop() {
        let audio = PlayerMenu.label(Self.tracks[1], locale: Self.en)
        #expect(audio.title == "English — Surround")
        #expect(audio.detail == "EAC3 · 5.1")
        #expect(PlayerMenu.label(Self.tracks[2], locale: Self.en).detail == "AAC · Stereo")
        #expect(PlayerMenu.label(Self.tracks[0], locale: Self.en).detail == "HEVC · 3840×2160")
        #expect(PlayerMenu.label(Self.tracks[3], locale: Self.en).detail == "SUBRIP · Forced")
        let bare = PlayerMenu.label(Track(kind: .audio, engineID: 7), locale: Self.en)
        #expect(bare.title == "Track 7")
        #expect(bare.detail == "")
        #expect(PlayerMenu.label(Track(kind: .sub, engineID: 2, externalURL: "https://srv/sub.srt", language: "zzz"), locale: Self.en).title == "ZZZ",
                "an unknown code shows upper-cased")
        #expect(PlayerMenu.label(Track(kind: .sub, engineID: 2, externalURL: "https://srv/sub.srt"), locale: Self.en).detail == "External")

        let stream = PlayerMenu.label(SubtitleStream(index: 5, format: .pgs, language: "fre", title: "Full", forced: true, hearingImpaired: true, external: true), locale: Self.en)
        #expect(stream.title == "French — Full")
        #expect(stream.detail == "PGS · Forced · SDH · External")
        #expect(PlayerMenu.label(SubtitleStream(index: 9, format: .other), locale: Self.en).title == "Track 9")
    }

    /// The boost works on decoded sound with mpv only: the desktop's hint
    /// for a bitstream, D14's on the system player.
    @Test func playerMenuBoostIsOffWhereItCannotWork() {
        #expect(PlayerMenu.boostUnavailable(Self.decision()) == nil)
        #expect(PlayerMenu.boostUnavailable(Self.decision(audio: .bitstream(format: .ac3, device: "TV", reencoded: true))) == nil, "a re-encode is decoded first")
        #expect(PlayerMenu.boostUnavailable(Self.decision(audio: .bitstream(format: .trueHD, device: "AVR", reencoded: false))) == "Not available while your receiver decodes the sound.")
        #expect(PlayerMenu.boostUnavailable(Self.decision(engine: .native)) == "Not available with the system player.")
        #expect(PlayerMenu.boostUnavailable(nil) == nil)
        #expect(PlayerMenu.boostHint(Self.decision()) == "Louder than 100 %.", "no limiter in this build: R-T15-1")
        #expect(PlayerMenu.boostHint(Self.decision(engine: .native)) == "Not available with the system player.")
    }

    /// The delays are mpv's; the row reads them to the tenth, signed.
    @Test func playerMenuDelaysReadSignedTenths() {
        #expect(PlayerMenu.delayUnavailable(Self.decision()) == nil)
        #expect(PlayerMenu.delayUnavailable(Self.decision(engine: .native)) == "Not available with the system player.")
        #expect(PlayerMenu.delayLabel(seconds: 0) == "0 s")
        #expect(PlayerMenu.delayLabel(seconds: 0.04) == "0 s")
        #expect(PlayerMenu.delayLabel(seconds: 0.3) == "+0.3 s")
        #expect(PlayerMenu.delayLabel(seconds: -1.2) == "−1.2 s")
        #expect(PlayerMenu.delayLabel(seconds: 10) == "+10.0 s")
    }

    /// "Measured now": "—" until the engine has answered (mpv's first read
    /// is empty), never zeros; the system player's one bitrate is the stream's.
    @Test func playerMenuMeasuresShowDashesUntilRead() {
        let empty = PlaybackInfoPage.measured(nil, native: false)
        #expect(empty.map(\.0) == ["Video in", "Video out", "Audio in", "Audio out", "Frames", "A/V sync", "Bitrate"])
        #expect(empty.map(\.1) == ["—", "—", "—", "—", "—", "—", "video — · audio —"])
        #expect(PlaybackInfoPage.measured(LiveStats(), native: true).last?.1 == "stream —")

        let stats = LiveStats(
            hwdec: "videotoolbox",
            videoIn: VideoParams(width: 1920, height: 1080, pixelFormat: "nv12", primaries: "bt.709", gamma: "bt.1886"),
            audioIn: AudioParams(format: "floatp", channels: "5.1", sampleRate: 48_000),
            audioOut: AudioParams(format: "float", channels: "stereo", sampleRate: 48_000), currentAO: "avfoundation",
            containerFPS: 23.976, displayFPS: 60, droppedFrames: 0, decoderDroppedFrames: 2, avsync: 0.0123,
            videoBitrate: 8_000_000, audioBitrate: 640_000)
        let rows = PlaybackInfoPage.measured(stats, native: false).map(\.1)
        #expect(rows == [
            "1920×1080 nv12 · bt.709 / bt.1886", "—", "floatp · 5.1 · 48000 Hz", "float · stereo · 48000 Hz avfoundation",
            "23.976 fps · display 60.00 Hz · dropped 0 / decoder 2", "12.3 ms", "video 8.0 Mb/s · audio 640 kb/s",
        ])
        #expect(PlaybackInfoPage.measured(LiveStats(videoBitrate: 9_500_000), native: true).last?.1 == "stream 9.5 Mb/s")

        let plan = Self.decision()
        #expect(PlaybackInfoPage.decoding(stats, decision: plan) == "Graphics card (videotoolbox)")
        #expect(PlaybackInfoPage.decoding(LiveStats(hwdec: "no"), decision: plan) == "Processor (software)")
        var hardware = plan
        hardware.hardwareDecode = true
        #expect(PlaybackInfoPage.decoding(nil, decision: hardware) == "Graphics card")
        #expect(PlaybackInfoPage.decoding(nil, decision: plan) == "—")
    }
}
