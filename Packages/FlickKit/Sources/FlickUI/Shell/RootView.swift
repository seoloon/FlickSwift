import SwiftUI

/// The app's only view: the shell, with the app model and the appearance
/// settings in the environment.
public struct RootView: View {
    private let app = AppModel.shared

    public init() {}

    public var body: some View {
        let appearance = app.settings.appearance
        Shell()
            .environment(app)
            .environment(app.router)
            .environment(app.ambient)
            .environment(app.registry)
            .environment(\.imageLoader, app.images)
            .environment(\.frostedGlass, appearance.blur)
            .environment(\.animationIntensity, appearance.animationIntensity)
            .foregroundStyle(.white)
            .tint(.white)
            .preferredColorScheme(.dark)
            .task { await app.start() }
    }
}
