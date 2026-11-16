import Foundation

/// Streaming caps and display limits. Port of `DESK/ui/src/lib/quality.ts`.
///
/// A network cap only matters when the file is heavier: the server then
/// transcodes at that bitrate and scales the picture down to the resolution
/// in brackets (`maxWidthForBitrate`). The pairs follow usual real-time
/// encoder ladders: 4K ≈ 25+ Mb/s, 1080p ≈ 6–20, 720p ≈ 3–4, 480p ≈ 1.5–2,
/// 360p ≈ 1. The display limit is client-side only: the file is downloaded
/// as before, the picture is scaled down before it is drawn (D12).
enum Quality {
    struct Tier: Hashable, Sendable {
        /// `nil`: no limit.
        var bitrate: Int?
        var label: String
        var detail: String
    }

    /// `QUALITY_TIERS`.
    static var tiers: [Tier] {
        [
            Tier(bitrate: nil, label: L("Original"), detail: L("No limit")),
            Tier(bitrate: 80_000_000, label: megabits(80), detail: L("4K high")),
            Tier(bitrate: 40_000_000, label: megabits(40), detail: "4K"),
            Tier(bitrate: 20_000_000, label: megabits(20), detail: L("1080p high")),
            Tier(bitrate: 12_000_000, label: megabits(12), detail: "1080p"),
            Tier(bitrate: 8_000_000, label: megabits(8), detail: L("1080p low")),
            Tier(bitrate: 4_000_000, label: megabits(4), detail: "720p"),
            Tier(bitrate: 2_000_000, label: megabits(2), detail: "480p"),
            Tier(bitrate: 1_000_000, label: megabits(1), detail: "360p"),
        ]
    }

    /// The tier for a stored cap; an unknown value from older settings shows
    /// as it is (in whole Mb/s, rounded like `toFixed(0)`).
    static func tier(for bitrate: Int?) -> Tier {
        tiers.first { $0.bitrate == bitrate }
            ?? Tier(bitrate: bitrate, label: megabits(Int((Double(bitrate ?? 0) / 1e6).rounded())), detail: "")
    }

    /// `qualityText`: the label, with its resolution in brackets when it has
    /// one (the desktop prints empty brackets for an unknown cap).
    static func text(_ tier: Tier) -> String {
        tier.bitrate == nil || tier.detail.isEmpty ? tier.label : L("\(tier.label) (\(tier.detail))")
    }

    /// `"80 Mb/s"`; the number is printed plainly, never grouped.
    private static func megabits(_ n: Int) -> String { L("\(String(n)) Mb/s") }

    // MARK: Display limit

    struct DisplayTier: Hashable, Sendable {
        var height: Int
        var label: String
        var detail: String?
    }

    /// The top setting; it means no limit (`DISPLAY_TOP`).
    static let displayTop = 2160

    /// `DISPLAY_TIERS`.
    static let allDisplayTiers: [DisplayTier] = [
        DisplayTier(height: 360, label: "360p"),
        DisplayTier(height: 480, label: "480p"),
        DisplayTier(height: 720, label: "720p"),
        DisplayTier(height: 1080, label: "1080p"),
        DisplayTier(height: 1440, label: "1440p"),
        DisplayTier(height: displayTop, label: "4K"),
    ]

    /// Tiers worth offering for a picture `sourceHeight` lines tall (all when
    /// unknown): never one the file cannot reach. The top entry stands for
    /// "as the file is".
    static func displayTiers(sourceHeight: Int?) -> [DisplayTier] {
        guard let sourceHeight, sourceHeight > 0 else { return allDisplayTiers }
        let below = allDisplayTiers.filter { $0.height < displayTop && $0.height < sourceHeight }
        return below + [DisplayTier(height: displayTop, label: L("Maximum"), detail: L("As the file is · \(String(sourceHeight))p"))]
    }

    /// The tier a stored limit falls on for this picture (anything at or
    /// above it is "Maximum").
    static func displaySelected(_ limit: Int, sourceHeight: Int?) -> Int {
        limit >= (sourceHeight ?? displayTop) ? displayTop : limit
    }

    /// `DISPLAY_NOTE`, word for word on macOS; elsewhere it says "this
    /// device" (ruling R-T13-2, as the platform notes of the plan).
    static var displayNote: String {
        #if os(macOS)
        L("Only changes how the picture is drawn on this computer, to ease the graphics card; the processor works more. It does not change what is downloaded: for that, use the network limit.")
        #else
        L("Only changes how the picture is drawn on this device, to ease the graphics card; the processor works more. It does not change what is downloaded: for that, use the network limit.")
        #endif
    }
}
