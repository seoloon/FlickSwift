import SwiftUI
import Observation

/// Flick Frame scale: the desktop sizes everything in rem and
/// `html.frame { font-size: clamp(15.3px, 1.0625vw, 34px) }`, so every length
/// is multiplied by that root size over 16 px.
@MainActor @Observable
final class FrameScale {
    static let shared = FrameScale()

    private(set) var factor: CGFloat

    private init() {
        #if os(tvOS)
        // A tvOS screen is always 1920 pt wide: fixed for the whole run.
        factor = Self.factor(frame: true, width: 1920)
        #else
        factor = 1 // `FrameShell` calls `update` on macOS / iPad.
        #endif
    }

    func update(frame: Bool, width: CGFloat) {
        let next = Self.factor(frame: frame, width: width)
        if next != factor { factor = next }
    }

    nonisolated static func factor(frame: Bool, width: CGFloat) -> CGFloat {
        frame ? min(34, max(15.3, 0.010625 * width)) / 16 : 1
    }
}

extension Font {
    /// `Font.system(size:weight:design:)` scaled by the Flick Frame factor (1 outside the Frame).
    @MainActor
    static func flick(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        .system(size: legible(size) * FrameScale.shared.factor, weight: weight ?? .regular, design: design ?? .default)
    }

    /// Read from three metres, nothing on a television is set under 14 (≈ 18 pt
    /// on screen): card subtitles, hints, menu details and player times were 11–13.
    nonisolated static func legible(_ size: CGFloat) -> CGFloat {
        #if os(tvOS)
        max(size, 14)
        #else
        size
        #endif
    }
}

extension CGFloat {
    /// A fixed component length scaled by the Flick Frame factor.
    @MainActor var ui: CGFloat { self * FrameScale.shared.factor }
}

// Bare literals (`36.ui`) default to Int / Double, not CGFloat.
extension Int {
    @MainActor var ui: CGFloat { CGFloat(self).ui }
}

extension Double {
    @MainActor var ui: CGFloat { CGFloat(self).ui }
}
