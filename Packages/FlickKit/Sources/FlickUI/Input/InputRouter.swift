import SwiftUI

/// One window's priority stack of action handlers (`onAction` and
/// `dispatch` in `DESK/ui/src/nav/input.ts`): screens join it for the
/// actions they own (the player takes play / pause and seeking), the most
/// recent first; what none takes goes to `fallback`, the window's own
/// (`GlobalActions`: Back and the View button). Fed by the game
/// controllers (`GamepadInput`).
@MainActor final class InputRouter {
    typealias Handler = @MainActor (InputAction) -> Bool

    /// A handler's place in the stack: it leaves when released or cancelled.
    @MainActor final class Token {
        private weak var router: InputRouter?
        private let id: Int

        fileprivate init(router: InputRouter, id: Int) {
            self.router = router
            self.id = id
        }

        func cancel() {
            router?.entries.removeAll { $0.id == id }
            router = nil
        }

        isolated deinit { cancel() }
    }

    private var entries: [(id: Int, pinned: Bool, handler: Handler)] = []
    private var nextID = 0
    /// After every handler: the window's own actions.
    var fallback: Handler?

    /// Registers `handler` ahead of the others (latest wins). `pinned`: also
    /// ahead of the unpinned ones registered later (the launch intro's, R-C4-1).
    func on(pinned: Bool = false, _ handler: @escaping Handler) -> Token {
        nextID += 1
        let at = pinned ? 0 : (entries.firstIndex(where: { !$0.pinned }) ?? entries.count)
        entries.insert((nextID, pinned, handler), at: at)
        return Token(router: self, id: nextID)
    }

    /// Hands `action` to the handlers, newest first, then to `fallback`;
    /// whether one took it.
    @discardableResult
    func dispatch(_ action: InputAction) -> Bool {
        // A copy: a handler may join or leave the stack as it runs.
        for entry in entries where entry.handler(action) { return true }
        return fallback?(action) ?? false
    }

    /// `action`, else `fallback` when nothing took it (the bumpers seek in
    /// the player, else switch tabs).
    @discardableResult
    func dispatch(_ action: InputAction, orElse fallback: InputAction?) -> Bool {
        if dispatch(action) { return true }
        guard let fallback else { return false }
        return dispatch(fallback)
    }
}

extension EnvironmentValues {
    /// This window's `InputRouter` (`RootView`); none in previews.
    @Entry var inputRouter: InputRouter? = nil
}

extension View {
    /// Joins the window's `InputRouter` while on screen and `enabled`; the
    /// handler sees the view's latest values. Returns whether it took the action.
    func onInput(enabled: Bool = true, pinned: Bool = false, perform handler: @escaping InputRouter.Handler) -> some View {
        modifier(OnInput(enabled: enabled, pinned: pinned, handler: handler))
    }
}

private struct OnInput: ViewModifier {
    var enabled: Bool
    var pinned: Bool
    var handler: InputRouter.Handler
    @Environment(\.inputRouter) private var router
    @State private var slot = Slot()

    @MainActor private final class Slot {
        var handler: InputRouter.Handler = { _ in false }
        var token: InputRouter.Token?
    }

    func body(content: Content) -> some View {
        // Read at each action: the closure registered once keeps no stale values.
        slot.handler = handler
        return content
            .onAppear(perform: join)
            .onChange(of: enabled, join)
            .onDisappear { slot.token = nil }
    }

    private func join() {
        let slot = slot
        slot.token = enabled ? router?.on(pinned: pinned) { slot.handler($0) } : nil
    }
}
