import SwiftUI
import FlickUI

@main
struct FlickApp: App {
    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        #else
        WindowGroup {
            RootView()
        }
        #endif
    }
}
