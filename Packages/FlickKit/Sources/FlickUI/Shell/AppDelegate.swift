import Foundation

/// The orientations the app's Info.plist lists for a device (M2):
/// `UISupportedInterfaceOrientations~ipad` / `~iphone`, else the generic
/// `UISupportedInterfaceOrientations`; `nil` when it lists none.
enum InfoPlistOrientations {
    static func names(_ info: [String: Any], pad: Bool) -> [String]? {
        let key = "UISupportedInterfaceOrientations"
        for candidate in [key + (pad ? "~ipad" : "~iphone"), key] {
            if let names = info[candidate] as? [String], !names.isEmpty { return names }
        }
        return nil
    }
}

#if os(iOS)
import UIKit
import FlickServer
import FlickStorage

extension InfoPlistOrientations {
    /// The mask for `names` (unknown names are ignored).
    static func mask(_ names: [String]) -> UIInterfaceOrientationMask {
        names.reduce(into: []) { mask, name in
            switch name {
            case "UIInterfaceOrientationPortrait": mask.insert(.portrait)
            case "UIInterfaceOrientationPortraitUpsideDown": mask.insert(.portraitUpsideDown)
            case "UIInterfaceOrientationLandscapeLeft": mask.insert(.landscapeLeft)
            case "UIInterfaceOrientationLandscapeRight": mask.insert(.landscapeRight)
            default: break
            }
        }
    }
}

/// The app's UIKit delegate (iOS and iPadOS), for what SwiftUI scenes do
/// not cover: the player locks an iPhone in landscape while it is open
/// (`PlayerOrientation`, D13). Installed by the app with
/// `@UIApplicationDelegateAdaptor`.
public final class FlickAppDelegate: NSObject, UIApplicationDelegate {
    /// What the bundle's Info.plist lists for this device, read once.
    private lazy var listed: UIInterfaceOrientationMask = {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let mask = InfoPlistOrientations.names(Bundle.main.infoDictionary ?? [:], pad: pad).map(InfoPlistOrientations.mask) ?? []
        // Nothing listed: UIKit's own defaults.
        return mask.isEmpty ? (pad ? .all : .allButUpsideDown) : mask
    }()

    public func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PlayerOrientation.lock ?? listed
    }

    /// The download session has news (D-C5-3). The handler is kept until the session has told
    /// everything; the session and the downloads are made again here when the app was launched just for this.
    public func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                            completionHandler: @escaping () -> Void) {
        guard identifier == URLSessionTransport.identifier, let paths = try? Paths.standard(), let directory = paths.downloads else {
            completionHandler()
            return
        }
        URLSessionTransport.handleEvents(completionHandler)
        let settings = (try? Store(paths: paths))?.loadSettings()
        let cellular = settings?.downloads.cellular ?? false
        // A launch just for these events: the segments' servers may have their own certificate.
        URLSessionTransport.trust.trustAnyServer = settings?.network.allowInvalidCertificates ?? false
        _ = URLSessionTransport.shared(directory: directory, cellular: cellular)
        // A launch made just for these events builds the app model: its downloads take what
        // arrived and ask for the next segments before the handler lets the app sleep again.
        Task { await AppModel.shared.downloads?.finishBackgroundEvents() }
    }
}
#endif
