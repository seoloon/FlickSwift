import SwiftUI

// Siri Remote focus (tvOS). The focus engine only moves to what lies in the
// direction pressed, and when the focused control goes away (a page pushed
// over it, a dialog opened or closed) it falls back to the tab bar. These
// helpers give it regions to aim at and a place to land. Elsewhere they
// change nothing: the keyboard focus of macOS and iPadOS stays as it was.

extension EnvironmentValues {
    /// Disabled only so the remote's left / right stay on a row beside it
    /// (`ArrowsHeldKey`): that is not out of reach, so a control here neither
    /// keeps nor takes back the focus (`remembersRemoteFocus`). Without it,
    /// the Settings column took the focus back as soon as the remote left a
    /// row with arrows, and nothing under that row could be reached.
    @Entry var heldAside = false
}

extension View {
    /// A region the focus engine enters as a whole on tvOS (a column, a
    /// card), even when nothing in it lines up with the focused view.
    func tvFocusSection() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        self
        #endif
    }

    /// tvOS: this row's controls are reachable from anywhere above or below
    /// across the whole width, not only from what sits straight in line
    /// (a lone button at the left: Back, Leave, the chat).
    func tvFocusRow() -> some View {
        #if os(tvOS)
        frame(maxWidth: .infinity, alignment: .leading).focusSection()
        #else
        self
        #endif
    }

    /// tvOS: a button row under a full-width field. "Down" from the field aims
    /// at the button nearest its centre, so the row designates the one to land
    /// on (`first`, tagged with `tvFocusTag`). Unverified on a device: HANDOFF
    /// §0.00 found `defaultFocus(priority: .userInitiated)` ineffective for
    /// entering Settings from the bar; the section itself is the fallback.
    func tvEntersOnFirst<V: Hashable>(_ focus: FocusState<V?>.Binding, _ first: V) -> some View {
        #if os(tvOS)
        focusSection().defaultFocus(focus, first, priority: .userInitiated)
        #else
        self
        #endif
    }

    /// tvOS: tags a button for `tvEntersOnFirst`.
    func tvFocusTag<V: Hashable>(_ focus: FocusState<V?>.Binding, _ value: V) -> some View {
        #if os(tvOS)
        focused(focus, equals: value)
        #else
        self
        #endif
    }

    /// tvOS: this control takes the remote's focus when it appears (a page's
    /// main action, such as a title's Play), unless `take` is false. It also
    /// remembers it, as `remembersRemoteFocus`.
    func takesRemoteFocusOnAppear(_ take: Bool = true) -> some View {
        modifier(RemoteFocusMemory(takeOnAppear: take))
    }

    /// tvOS: a control that had the remote's focus when the screen under it
    /// went out of reach (a dialog over it, a page pushed on top, the
    /// profile picker, the player's cover) takes it back when the screen is
    /// back, instead of leaving it on the tab bar.
    func remembersRemoteFocus() -> some View {
        modifier(RemoteFocusMemory(takeOnAppear: false))
    }
}

private struct RemoteFocusMemory: ViewModifier {
    var takeOnAppear: Bool
    #if os(tvOS)
    @FocusState private var focused: Bool
    /// It had focus last while reachable.
    @State private var hadFocus = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.heldAside) private var heldAside
    /// The player's cover leaves the screen under it enabled (`PlayerLayer`).
    @Environment(Router.self) private var router: Router?
    #endif

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focused($focused)
            // Losing focus because the screen went out of reach does not count.
            .onChange(of: focused) { _, now in if reachable { hadFocus = now } }
            .onChange(of: reachable) { _, now in
                guard now, hadFocus else { return }
                Task { @MainActor in
                    focused = true
                    // The player's cover may still be leaving and hold the focus: ask again once it is gone.
                    try? await Task.sleep(for: .milliseconds(600))
                    if hadFocus, !focused { focused = true }
                }
            }
            // Once the page it belongs to is in the hierarchy and enabled.
            .onAppear { if takeOnAppear { Task { @MainActor in focused = true } } }
        #else
        content
        #endif
    }

    #if os(tvOS)
    private var reachable: Bool { (enabled || heldAside) && router?.player == nil }
    #endif
}
