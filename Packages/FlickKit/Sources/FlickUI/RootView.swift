import SwiftUI

public struct RootView: View {
    public init() {}

    public var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Text("Flick")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
        }
    }
}
