import SwiftUI

extension View {
    /// tvOS: a line of text the remote can land on, so a long page scrolls
    /// line by line (the focus engine only scrolls to what takes focus).
    @ViewBuilder func readableLine() -> some View {
        #if os(tvOS)
        modifier(ReadableLine())
        #else
        self
        #endif
    }
}

#if os(tvOS)
private struct ReadableLine: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8.ui)
            .padding(.vertical, 4.ui)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(focused ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8.ui, style: .continuous))
            .focusable()
            .focused($focused)
            .flickAnimation(.easeOut(duration: 0.15), value: focused)
    }
}
#endif
