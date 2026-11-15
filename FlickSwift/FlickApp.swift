import SwiftUI
import FlickUI
#if DEBUG
import FlickPlayer
#endif

@main
struct FlickApp: App {
    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            content
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        #else
        WindowGroup {
            content
        }
        #endif
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        // `-FlickSpike <path>`: the MPVKit spike (chantier 2, Task 1) instead of the app.
        if let target = MPVSpike.target {
            MPVSpikeView(target: target)
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }
}
