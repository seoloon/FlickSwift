import SwiftUI

/// Glass back arrow for pages reached by drilling in (a title, a library).
/// Keyboard and remote users also have Back (Escape, Menu); this is for the
/// pointer and touch. Goes Home when there is no history of ours behind.
struct BackButton: View {
    @Environment(Router.self) private var router: Router?

    var body: some View {
        FlickButton(icon: "arrow.left", size: .icon, label: L("Back")) { router?.goBack() }
            // "Up" from any control under it reaches it (the sort strip's right end).
            .tvFocusRow()
    }
}

#Preview {
    BackButton()
        .environment(Router())
        .padding(40)
        .background(Theme.background)
}
