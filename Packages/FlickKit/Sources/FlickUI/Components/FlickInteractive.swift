import SwiftUI

/// Gives its content "active" = keyboard / remote focus, the spatial focus
/// (`flickFocusable(activate:)`) or pointer hover. Place it inside a
/// `Button` label / style body so `isFocused` is the button's.
struct FlickInteractive<Content: View>: View {
    @ViewBuilder var content: (_ active: Bool) -> Content
    @Environment(\.isFocused) private var isFocused
    @Environment(\.spatialFocused) private var spatialFocused
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let view = content(isEnabled && (isFocused || hovering || spatialFocused))
        #if os(tvOS)
        view
        #else
        view.onHover { hovering = $0 }
        #endif
    }
}

/// Like `FlickInteractive`, with focus and hover kept apart: cards lift
/// further under focus than under the pointer, and settings rows only turn
/// white under focus.
struct FlickFocusHover<Content: View>: View {
    @ViewBuilder var content: (_ focused: Bool, _ hovering: Bool) -> Content
    @Environment(\.isFocused) private var isFocused
    @Environment(\.spatialFocused) private var spatialFocused
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let view = content(isEnabled && (isFocused || spatialFocused), isEnabled && hovering)
        #if os(tvOS)
        view
        #else
        view.onHover { hovering = $0 }
        #endif
    }
}

/// A button style that draws nothing itself: the label does, via `FlickInteractive`.
/// It only reports presses as a scale.
struct FlickPressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .flickAnimation(Motion.focus, value: configuration.isPressed)
    }
}

extension View {
    /// No system focus ring: the label draws focus itself. Buttons keep their
    /// native focusability (tvOS always; macOS / iPad with Full Keyboard
    /// Access), so Space / Return activate them. An extra `.focusable()` was
    /// checked at runtime on macOS (task 12): it made buttons take focus at
    /// window opening (drawn active) and swallowed Space / Return.
    func flickFocusable() -> some View {
        #if os(tvOS)
        self
        #else
        self.focusEffectDisabled()
        #endif
    }

    /// `flickFocusable()`, and on macOS and iPad a target of the window's
    /// spatial focus (`useTv`): the arrows and a controller reach it, Return
    /// and A run `activate`. On tvOS the system's focus engine does it all.
    func flickFocusable(activate: @escaping () -> Void) -> some View {
        #if os(tvOS)
        flickFocusable()
        #else
        flickFocusable().modifier(SpatialTarget(activate: activate))
        #endif
    }
}

extension EnvironmentValues {
    /// This window's spatial focus (`RootView`); none in previews.
    @Entry var spatialFocus: SpatialFocus? = nil
    /// The spatial focus is on this target and shows (`FlickInteractive` reads it).
    @Entry var spatialFocused = false
    /// The layer targets join: a dialog, the profile picker and the quick
    /// switch raise it, and only the top one is reachable.
    @Entry var focusLayer = 0
    /// Brings a target into view (the `ScrollViewReader`s of `Shelf` and `ScreenScroll`).
    @Entry var scrollTarget: ScrollTarget? = nil
}

/// Brings a target into view: set by a `ScrollViewReader`, called with the target's id.
struct ScrollTarget {
    let scroll: @MainActor (AnyHashable) -> Void
    init(_ scroll: @escaping @MainActor (AnyHashable) -> Void) { self.scroll = scroll }
    @MainActor func callAsFunction(_ id: AnyHashable) { scroll(id) }
}

/// The shown spatial focus is on a target inside (Norigin's `hasFocusedChild`).
struct SpatialFocusWithin: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

#if !os(tvOS)
/// One target of the spatial focus: its frame in the window, its layer and
/// its action, while on screen and enabled. Focused, it asks to be seen.
private struct SpatialTarget: ViewModifier {
    var activate: () -> Void
    @Environment(\.spatialFocus) private var focus
    @Environment(\.focusLayer) private var layer
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scrollTarget) private var scrollTarget
    @State private var id: AnyHashable = UUID()
    @State private var slot = Slot()

    @MainActor private final class Slot {
        var activate: () -> Void = {}
        var frame = CGRect.zero
    }

    func body(content: Content) -> some View {
        // Read at each activation: the action registered once keeps no stale values.
        slot.activate = activate
        // Only on the top layer: an opener under a dialog stays unlit, and its row keys idle.
        let focused = focus.map { $0.active && $0.current == id && $0.topLayer == layer } ?? false
        return content
            .environment(\.spatialFocused, focused)
            .transformPreference(SpatialFocusWithin.self) { $0 = $0 || focused }
            .id(id)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                slot.frame = frame
                join()
            }
            .onAppear(perform: join)
            .onChange(of: isEnabled, join)
            .onChange(of: layer, join)
            .onDisappear { focus?.unregister(id) }
            .onChange(of: focused) { _, now in if now { scrollTarget?(id) } }
    }

    private func join() {
        guard let focus else { return }
        let slot = slot
        if isEnabled {
            focus.register(id, frame: slot.frame, layer: layer) { slot.activate() }
        } else {
            focus.unregister(id)
        }
    }
}

/// The pointer moving or a finger touching hides the spatial focus (the
/// desktop's `pointer` modality). Only a real move counts: content
/// scrolling under a still pointer does not.
struct PointerHidesFocus: ViewModifier {
    var focus: SpatialFocus
    @State private var pointer = PointerSpot()

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                // `pointerUsed` writes only when the focus shows: a move redraws nothing.
                guard case .active(let at) = phase, pointer.moved(to: at) else { return }
                focus.pointerUsed()
            }
            #if os(iOS)
            // Only while the focus shows: touch-only use keeps its gestures untouched.
            .simultaneousGesture(TapGesture().onEnded { focus.pointerUsed() }, including: focus.active ? .all : .none)
            #endif
    }
}

/// Where the pointer last was and when it last really moved, out of
/// SwiftUI's state: following it writes nothing a view observes.
@MainActor final class PointerSpot {
    private(set) var at: CGPoint?
    var movedAt = ContinuousClock.now

    /// Records `point`; false when the pointer has not moved (content
    /// scrolling under a still pointer).
    @discardableResult
    func moved(to point: CGPoint, now: ContinuousClock.Instant = .now) -> Bool {
        guard point != at else { return false }
        at = point
        movedAt = now
        return true
    }
}
#endif
