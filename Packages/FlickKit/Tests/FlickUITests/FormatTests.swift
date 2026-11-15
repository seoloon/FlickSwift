import Testing
import SwiftUI
@testable import FlickUI

@Suite struct FormatTests {
    @Test func runtimeInHoursAndMinutes() {
        #expect(Format.runtime(ms: 92 * 60_000) == "1 h 32")
        #expect(Format.runtime(ms: 44 * 60_000) == "44 min")
        #expect(Format.runtime(ms: 0) == "")
        #expect(Format.runtime(ms: nil) == "")
    }

    @Test func playerClocks() {
        #expect(Format.clock(ms: 624_000) == "10:24")
        #expect(Format.clock(ms: 3_725_000) == "1:02:05")
        #expect(Format.clock(ms: -5) == "0:00")
    }

    @Test func resolutionsByClass() {
        #expect(Format.resolution(width: 3840, height: 1600) == "4K")
        #expect(Format.resolution(width: 1920, height: 800) == "1080p")
        #expect(Format.resolution(width: 720, height: 576) == "SD")
    }

    @Test func channelLayouts() {
        #expect(Format.channels(6) == "5.1")
        #expect(Format.channels(3) == "3 ch")
    }

    @Test func bitrates() {
        #expect(Format.bitrate(bps: 40_000_000) == "40.0 Mb/s")
        #expect(Format.bitrate(bps: 640_000) == "640 kb/s")
        #expect(Format.bitrate(bps: nil) == "")
    }
}

@Suite struct ThemeTests {
    @Test func themeBackgroundIsOklch011() {
        let c = Theme.backgroundRGBA
        for v in [c.r, c.g, c.b] { #expect(abs(v - 0.017) <= 0.003) }
        #expect(c.a == 1)
    }

    @Test func destructiveIsWarmRed() {
        let c = Theme.destructiveRGBA
        #expect(c.r > 0.9 && c.g < 0.5 && c.b < 0.5)
    }
}

/// Plan task 16: the end time is now plus what is left, at the desktop's
/// format (`hour: "2-digit", minute: "2-digit"` in the person's locale).
@Test func endTimeIsNowPlusRemainingRuntime() throws {
    let now = try Date("2026-01-01T20:00:00Z", strategy: .iso8601)
    #expect(Format.endDate(leftMs: 65 * 60_000, now: now) == now.addingTimeInterval(65 * 60))
    #expect(Format.endDate(leftMs: -5, now: now) == now, "nothing left ends now")
    let utc = TimeZone(identifier: "UTC")!
    #expect(Format.endTime(leftMs: 65 * 60_000, now: now, locale: Locale(identifier: "fr_FR"), timeZone: utc) == "21:05")
    let us = Format.endTime(leftMs: 65 * 60_000, now: now, locale: Locale(identifier: "en_US"), timeZone: utc)
    #expect(us.hasPrefix("09:05") && us.hasSuffix("PM"), "two-digit hour, as the desktop: \(us)")
}

