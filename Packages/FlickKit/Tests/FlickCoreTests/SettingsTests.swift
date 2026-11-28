import Foundation
import Testing
@testable import FlickCore

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

@Test func partialJsonFillsDefaults() throws {
    let s = try decode(Settings.self, #"{"audio":{"passthrough":true}}"#)
    #expect(s.audio.passthrough)
    #expect(s.audio.volume == 100)
    #expect(s.video == VideoSettings())
}

@Test func legacySubtitleFontFallsBackToPlatformDefault() throws {
    let s = try decode(Settings.self, #"{"subtitles":{"font":"Inter","scale":1.2}}"#)
    #expect(s.subtitles.fontFamily == "")
    #expect(s.subtitles.bold)
    #expect(s.subtitles.scale == 1.2)
}

@Test func bitrateLadderDownscalesBelow4kRates() {
    #expect(maxWidthForBitrate(80_000_000) == nil)
    #expect(maxWidthForBitrate(20_000_000) == 1920)
    #expect(maxWidthForBitrate(4_000_000) == 1280)
    #expect(maxWidthForBitrate(2_000_000) == 854)
    #expect(maxWidthForBitrate(1_000_000) == 640)
}

@Test func splitKeepsPersonalFieldsOutOfTheSharedBase() {
    var base = Settings()
    base.audio.passthrough = true
    var effective = base
    effective.subtitles.scale = 1.4
    effective.playback.preferredAudioLanguages = ["fra"]
    effective.playback.autoplayNext = false
    effective.audio.volume = 70 // a machine setting changed while a profile is active

    let (shared, prefs) = splitSettings(effective: effective, base: base)
    #expect(prefs.subtitles.scale == 1.4)
    #expect(prefs.preferredAudioLanguages == ["fra"])
    #expect(!prefs.autoplayNext)
    #expect(shared.audio.volume == 70)
    #expect(shared.audio.passthrough)
    #expect(shared.subtitles.scale == base.subtitles.scale, "the base keeps its own defaults")

    var merged = shared
    prefs.apply(to: &merged)
    #expect(merged == effective)
}

@Test func personalSettingsFillDefaultsFromPartialJson() throws {
    let p = try decode(PersonalSettings.self, #"{"autoplayNext":false}"#)
    #expect(!p.autoplayNext)
    #expect(p.subtitles == SubtitleSettings())
    #expect(p.resume == PlaybackSettings().resume)
}

@Test func settingsDecodeFromEmptyObjectGivesDefaults() throws {
    #expect(try decode(Settings.self, "{}") == Settings())
    #expect(try decode(PersonalSettings.self, "{}") == PersonalSettings())
}

@Test func defaultsAreTheDesktopOnes() {
    let s = Settings()
    #expect(s.general.language == nil && !s.general.startInMaxiFrame && s.general.checkForUpdates)
    #expect(s.appearance.accent == "#e8b04b" && s.appearance.animationIntensity == 1.0 && s.appearance.backgroundIntensity == 0.6)
    #expect(s.appearance.blur && s.appearance.density == .comfortable)
    #expect(s.playback.maxBitrate == nil && s.playback.allowDirectStream && s.playback.allowTranscode)
    #expect(s.playback.transcodeWithoutHwdecMinHeight == nil && s.playback.resume == .ask)
    #expect(s.playback.autoplayNext && s.playback.autoplayCountdownSecs == 5 && !s.playback.fullscreenOnPlay)
    #expect(s.playback.skipIntro == .button && s.playback.skipCredits == .button && s.playback.reportIntervalSecs == 10)
    #expect(s.playback.preferredAudioLanguages.isEmpty && s.playback.playerEngine == .automatic)
    #expect(s.audio.device == nil && s.audio.channels == .auto && !s.audio.passthrough)
    #expect(s.audio.passthroughFormats == [.ac3, .eac3, .dts, .dtsHD, .trueHD])
    #expect(!s.audio.exclusive && s.audio.normalization == .off && !s.audio.ac3Reencode)
    #expect(s.audio.volume == 100 && !s.audio.volumeBoost && s.audio.volumeBoostPercent == 150)
    #expect(s.video.hardwareDecoding == .auto && s.video.hdr == .auto && s.video.toneMapping == .auto)
    #expect(s.video.hdrPeakDetection && s.video.deinterlace == .auto && s.video.frameSync == .audio)
    #expect(!s.video.interpolation && s.video.maxResolution == 2160 && !s.video.matchDisplay)
    #expect(s.subtitles.mode == .smart && s.subtitles.languages.isEmpty && s.subtitles.fontFamily == "")
    #expect(s.subtitles.bold && s.subtitles.scale == 1.0 && s.subtitles.color == "#ffffff")
    #expect(s.subtitles.background == "#000000" && s.subtitles.backgroundOpacity == 0.0 && s.subtitles.outline == 1.6)
    #expect(s.subtitles.position == 100 && !s.subtitles.overrideASS)
    #expect(s.network.concurrentRequests == 6 && s.network.timeoutSecs == 15 && s.network.bufferMib == 150)
    #expect(s.network.proxy == nil && s.network.ipFamily == .any && !s.network.allowInvalidCertificates)
    #expect(s.cache.imageCacheMib == 1024 && s.cache.metadataTTLSecs == 300)
    #expect(s.controller.enabled && s.controller.deadzone == 0.35 && !s.controller.swapConfirm)
    #expect(s.notifications.nextEpisode && s.notifications.serverOffline)
    #expect(s.privacy.reportProgress)
    #expect(s.flickSync.enabled && s.flickSync.displayName == nil)
    #expect(s.advanced.extraMPVOptions.isEmpty && s.advanced.logLevel == "info" && !s.advanced.showDebugOverlay)
}

@Test func settingsKeepTheDesktopKeys() throws {
    var s = Settings()
    s.advanced.extraMPVOptions = [MPVOption(name: "hwdec", value: "no")]
    s.flickSync.displayName = "Sam"
    let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
    let advanced = try #require(object["advanced"] as? [String: Any])
    #expect(advanced["extraMpvOptions"] as? [[String]] == [["hwdec", "no"]])
    #expect((object["flicksync"] as? [String: Any])?["displayName"] as? String == "Sam")
    #expect((object["cache"] as? [String: Any])?["metadataTtlSecs"] as? Int == 300)
    #expect((object["subtitles"] as? [String: Any])?["overrideAss"] as? Bool == false)
    let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
    #expect(back == s)
}

/// Same camelCase rule as every other value (`forceSdr`): "alwaysMpv".
@Test func theEngineChoiceIsStoredInCamelCase() throws {
    var s = Settings()
    s.playback.playerEngine = .alwaysMPV
    let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
    #expect((object["playback"] as? [String: Any])?["playerEngine"] as? String == "alwaysMpv")
}


/// D-C5-6: Wi-Fi only until the user allows cellular, under the `downloads` key.
@Test func downloadsCellularDefaultsOff() throws {
    #expect(!Settings().downloads.cellular)
    #expect(try !decode(Settings.self, #"{}"#).downloads.cellular)
    #expect(try decode(Settings.self, #"{"downloads":{"cellular":true}}"#).downloads.cellular)
    var s = Settings()
    s.downloads.cellular = true
    let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
    #expect((object["downloads"] as? [String: Any])?["cellular"] as? Bool == true)
}
