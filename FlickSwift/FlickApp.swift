import SwiftUI
import FlickUI

@main
struct FlickApp: App {
    #if os(iOS)
    /// The iPhone's landscape lock while the player is open.
    @UIApplicationDelegateAdaptor(FlickAppDelegate.self) private var delegate
    #elseif os(macOS)
    /// Quitting sends the Stop report of the title playing first.
    @NSApplicationDelegateAdaptor(FlickMacAppDelegate.self) private var delegate
    #endif

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        // View › Flick Frame (⇧⌘F).
        .commands { FrameCommands() }
        #else
        WindowGroup {
            RootView()
        }
        #endif
    }
}
