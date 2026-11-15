import Foundation
import FlickCore
import AVFoundation
#if os(macOS)
import AppKit
#elseif os(iOS) || os(tvOS)
import UIKit
#endif

/// Display probing. Port of `DESK/crates/capabilities/src/macos/mod.rs`
/// (screens and EDR headroom); the iOS / tvOS half is new.
///
/// The screen is reported as it is (D5): the desktop's stop-gap, which
/// downgraded an active EDR screen to "supported but off" because its OpenGL
/// layer could not show PQ, is not ported. mpv's own limit goes through
/// `MPVAbilities.hdrOutput` in the decision engine instead.
public enum DisplayProbe {
    /// Maps an EDR headroom (`NSScreen.maximumPotentialExtendedDynamicRangeColorComponentValue`,
    /// `UIScreen.potentialEDRHeadroom`; > 1.0 means the screen composes EDR)
    /// to an `HDRState`. On iOS / tvOS, `AVPlayer.eligibleForHDRPlayback`
    /// tells a screen that cannot do HDR at all from one whose HDR is off;
    /// macOS keeps the desktop's mapping (`nil`).
    static func hdrStateFromEDRHeadroom(_ headroom: Double, eligibleForHDRPlayback: Bool? = nil) -> HDRState {
        if headroom > 1.0 {
            .active(maxLuminance: nil, minLuminance: nil, maxFullFrameLuminance: nil)
        } else if eligibleForHDRPlayback == false {
            .unsupported
        } else {
            .supportedButOff
        }
    }

    /// `AVPlayer.availableHDRModes` (the only API that names Dolby Vision) is
    /// deprecated on iOS / tvOS 26 for `eligibleForHDRPlayback`, which does
    /// not, and unavailable on macOS. Hence `dolbyVision = nil` everywhere.
    static let dolbyVisionNote = "Dolby Vision display support is not exposed by the SDK (AVPlayer.availableHDRModes is deprecated since iOS / tvOS 26 and unavailable on macOS); reported as unknown."

    #if os(macOS)
    @MainActor public static func probe(notes: inout [String]) -> [DisplayCapabilities] {
        let displays = NSScreen.screens.enumerated().map { i, screen in
            let frame = screen.frame
            let headroom = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
            return DisplayCapabilities(
                id: screenID(screen) ?? "nsscreen-\(i)",
                name: screen.localizedName,
                isPrimary: i == 0,
                width: Int(frame.width),
                height: Int(frame.height),
                hdr: hdrStateFromEDRHeadroom(headroom),
                dolbyVision: nil,
                switchesToHDR: false,
                bounds: Rect(x: Int(frame.origin.x), y: Int(frame.origin.y), width: Int(frame.width), height: Int(frame.height))
            )
        }
        notes.append(dolbyVisionNote)
        return displays
    }

    /// The screen's `CGDirectDisplayID` (`NSScreenNumber`), the id the player
    /// finds from its window's screen.
    @MainActor static func screenID(_ screen: NSScreen) -> String? {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { String($0.uint32Value) }
    }

    #elseif os(iOS) || os(tvOS)
    /// The screens of the connected window scenes (`UIScreen.main` and
    /// `UIScreen.screens` are deprecated). The app's own screen comes first,
    /// id `main`; external screens are `external-<n>`.
    @MainActor public static func probe(notes: inout [String]) -> [DisplayCapabilities] {
        var screens: [(screen: UIScreen, isPrimary: Bool)] = []
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            let isPrimary = scene.session.role == .windowApplication
            if let i = screens.firstIndex(where: { $0.screen === scene.screen }) {
                screens[i].isPrimary = screens[i].isPrimary || isPrimary
            } else {
                screens.append((scene.screen, isPrimary))
            }
        }
        guard !screens.isEmpty else {
            notes.append("No window scene is connected yet; displays are unknown until one connects.")
            return []
        }
        screens.sort { $0.isPrimary && !$1.isPrimary }
        let eligible = AVPlayer.eligibleForHDRPlayback
        var external = 0
        let displays = screens.map { screen, isPrimary in
            let id: String
            if isPrimary {
                id = "main"
            } else {
                external += 1
                id = "external-\(external)"
            }
            let pixels = screen.nativeBounds.size
            let points = screen.bounds
            #if os(tvOS)
            // The TV switches to HDR for HDR content (`AVDisplayCriteria`);
            // the headroom tells the mode it is in now.
            let name = "TV"
            let switchesToHDR = eligible
            #else
            let name = isPrimary ? "Built-in Display" : "External Display"
            let switchesToHDR = false
            #endif
            return DisplayCapabilities(
                id: id,
                name: name,
                isPrimary: isPrimary,
                width: Int(pixels.width),
                height: Int(pixels.height),
                hdr: hdrStateFromEDRHeadroom(Double(screen.potentialEDRHeadroom), eligibleForHDRPlayback: eligible),
                dolbyVision: nil,
                switchesToHDR: switchesToHDR,
                bounds: Rect(x: Int(points.origin.x), y: Int(points.origin.y), width: Int(points.width), height: Int(points.height))
            )
        }
        notes.append(dolbyVisionNote)
        return displays
    }
    #endif
}
