import SwiftUI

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
                if ProcessInfo.processInfo.arguments.contains("-FlickDemoServers") { router.go(.settings(section: "servers")) }
            }
            #endif
    }
}
