#if os(iOS)
import UIKit

/// The app's UIKit delegate (iOS and iPadOS), for what SwiftUI scenes do
/// not cover: the player locks an iPhone in landscape while it is open
/// (`PlayerOrientation`, D13). Installed by the app with
/// `@UIApplicationDelegateAdaptor`.
public final class FlickAppDelegate: NSObject, UIApplicationDelegate {
    public func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if let lock = PlayerOrientation.lock { return lock }
        // Info.plist: every orientation on iPad, all but upside down on iPhone.
        return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
}
#endif
