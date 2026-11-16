import Testing
import FlickCore
@testable import FlickUI

// `Quality`: the network caps and display limits of `DESK/ui/src/lib/quality.ts`.
@Suite struct QualityTests {
    @Test func networkTiersAreTheDesktopLadder() {
        #expect(Quality.tiers.map(\.bitrate) == [nil, 80_000_000, 40_000_000, 20_000_000, 12_000_000, 8_000_000, 4_000_000, 2_000_000, 1_000_000])
        #expect(Quality.tiers.map(\.label) == ["Original", "80 Mb/s", "40 Mb/s", "20 Mb/s", "12 Mb/s", "8 Mb/s", "4 Mb/s", "2 Mb/s", "1 Mb/s"])
        #expect(Quality.tiers.map(\.detail) == ["No limit", "4K high", "4K", "1080p high", "1080p", "1080p low", "720p", "480p", "360p"])
        #expect(Quality.text(Quality.tier(for: nil)) == "Original")
        #expect(Quality.text(Quality.tier(for: 20_000_000)) == "20 Mb/s (1080p high)")
    }

    /// A cap from older settings that is no longer a tier shows as it is.
    @Test func unknownStoredCapShowsAsIs() {
        let tier = Quality.tier(for: 15_000_000)
        #expect(tier.bitrate == 15_000_000)
        #expect(tier.label == "15 Mb/s")
        #expect(tier.detail == "")
        #expect(Quality.text(tier) == "15 Mb/s")
        #expect(Quality.tier(for: 2_500_000).label == "3 Mb/s", "rounded like toFixed(0)")
    }

    /// Only the sizes the picture can reach; the top entry stands for "as the file is".
    @Test func displayTiersNeverOfferMoreThanTheFile() {
        #expect(Quality.displayTop == 2160)
        #expect(Quality.displayTiers(sourceHeight: nil).map(\.label) == ["360p", "480p", "720p", "1080p", "1440p", "4K"], "every tier when unknown")
        let hd = Quality.displayTiers(sourceHeight: 1080)
        #expect(hd.map(\.height) == [360, 480, 720, 2160])
        #expect(hd.map(\.label) == ["360p", "480p", "720p", "Maximum"])
        #expect(hd.last?.detail == "As the file is · 1080p")
        #expect(Quality.displayTiers(sourceHeight: 2160).map(\.height) == [360, 480, 720, 1080, 1440, 2160])
        #expect(Quality.displayTiers(sourceHeight: 300).map(\.height) == [2160], "a tiny file only offers itself")

        #expect(Quality.displaySelected(1080, sourceHeight: 1080) == 2160, "at or above the file is Maximum")
        #expect(Quality.displaySelected(720, sourceHeight: 1080) == 720)
        #expect(Quality.displaySelected(1440, sourceHeight: nil) == 1440)
        #expect(Quality.displaySelected(2160, sourceHeight: nil) == 2160)
    }

    /// The desktop's note on macOS; "this device" on iPhone, iPad and Apple TV (R-T13-2).
    @Test func displayNoteNamesThePlatform() {
        #if os(macOS)
        #expect(Quality.displayNote == "Only changes how the picture is drawn on this computer, to ease the graphics card; the processor works more. It does not change what is downloaded: for that, use the network limit.")
        #else
        #expect(Quality.displayNote == "Only changes how the picture is drawn on this device, to ease the graphics card; the processor works more. It does not change what is downloaded: for that, use the network limit.")
        #endif
    }
}
