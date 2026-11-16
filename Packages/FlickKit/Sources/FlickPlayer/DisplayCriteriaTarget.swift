#if os(tvOS)
import AVFoundation
import AVKit
import UIKit
#endif

/// Where `PlayerSession` puts the display mode of *Match frame rate and
/// dynamic range* (`video.matchDisplay`, tvOS, D12). The criteria belong to
/// the window, not to an engine, so the session sets them at every load,
/// for mpv and AVPlayer alike, and clears them (`nil`) at stop. The session
/// has no window: the player screen binds one (`WindowDisplayCriteria`).
@MainActor
public protocol DisplayCriteriaTarget: AnyObject {
    /// `nil`: no preference (the TV keeps or returns to its own mode).
    func setDisplayCriteria(_ spec: NativeDisplayCriteria.Spec?)
}

#if os(tvOS)
/// The window's `avDisplayManager.preferredDisplayCriteria`.
@MainActor
public final class WindowDisplayCriteria: DisplayCriteriaTarget {
    public weak var window: UIWindow?

    public init(window: UIWindow? = nil) {
        self.window = window
    }

    public func setDisplayCriteria(_ spec: NativeDisplayCriteria.Spec?) {
        let criteria = spec.map { AVDisplayCriteria(refreshRate: $0.refreshRate, formatDescription: $0.formatDescription) }
        NativeDisplayCriteria.apply(criteria, to: window)
    }
}
#endif
