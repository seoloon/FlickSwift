import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The app's only view: the shell, with the shared app model, this
/// window's router and the appearance settings in the environment.
public struct RootView: View {
    private let app = AppModel.shared
    /// Per window (scene): each window navigates, and closes its dialogs, on its own.
    @State private var router = Router()

    public init() {}

    public var body: some View {
        let appearance = app.settings.appearance
        Shell()
            .environment(app)
            .environment(router)
            .environment(app.ambient)
            .environment(app.registry)
            .environment(\.imageLoader, app.images)
            .environment(\.frostedGlass, appearance.blur)
            .environment(\.animationIntensity, appearance.animationIntensity)
            .foregroundStyle(.white)
            .tint(.white)
            .preferredColorScheme(.dark)
            .task { await app.start() }
            #if DEBUG
            .task {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-FlickDemoServers") { router.go(.settings(section: "servers")) }
                if let i = args.firstIndex(of: "-FlickDemoSettings"), i + 1 < args.count {
                    router.go(.settings(section: args[i + 1] == "licenses" ? "advanced" : args[i + 1] == "root" ? nil : args[i + 1]))
                }
                if args.contains("-FlickDemoLibraries") { router.go(.libraries(kind: nil)) }
                if args.contains("-FlickDemoMovies") { router.go(.libraries(kind: .movies)) }
                if args.contains("-FlickDemoDetail") { router.go(.item(HomeDemo.ref(0), section: "home")) }
                if args.contains("-FlickDemoSeries") { router.go(.item(HomeDemo.ref(Int(DetailDemo.seriesKey)!), section: "home")) }
                if args.contains("-FlickDemoSearch") || args.contains("-FlickDemoSearchResults") { router.go(.search) }
                if args.contains("-FlickDemoGenre") { router.go(.search); router.go(.genre(.movie, "Science Fiction")) }
                if args.contains("-FlickDemoGrid") || args.contains("-FlickDemoScrolled"), let first = LibraryDemo.libraries.first?.libraries.first {
                    router.go(.libraries(kind: nil))
                    router.go(.library(first.id))
                }
            }
            // `-FlickDemoPlayer <file>`: the player on a local file (`PlayerDemo`).
            .task { await PlayerDemo.start(app: app, router: router) }
            #if os(macOS)
            // `-FlickSnapshot <file.png>`: the window as a picture after a while (no screen-recording permission needed).
            .task {
                let args = ProcessInfo.processInfo.arguments
                guard let at = args.firstIndex(of: "-FlickSnapshot"), at + 1 < args.count else { return }
                try? await Task.sleep(for: .seconds(14))
                guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[at + 1]))
            }
            #endif
            #endif
    }
}
