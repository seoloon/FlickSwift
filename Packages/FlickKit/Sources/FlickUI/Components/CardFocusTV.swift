import SwiftUI

/// Native tvOS card focus: the system lifts the image, gives it parallax and
/// the specular sheen (`.hoverEffect(.highlight)`); the views draw none of it.
enum CardFocusTV {
    /// The one switch. `false` brings back the drawn focus (scale, shadow,
    /// sheen, ring) on tvOS, should the native effect do nothing on `ArtworkImage`.
    #if os(tvOS)
    static let native = true
    #else
    static let native = false
    #endif
    /// The views draw their own focus (always off tvOS, and on tvOS with `native` off).
    static var drawn: Bool { !native }
}

extension View {
    /// tvOS: the system's lift on this image, hit-tested as `shape`. Elsewhere: unchanged.
    @ViewBuilder
    func tvCardFocus(focused: Bool, shape: some Shape) -> some View {
        #if os(tvOS)
        if CardFocusTV.native {
            contentShape(.hoverEffect, shape).hoverEffect(.highlight)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(tvOS)
/// The title under a card: it steps down 8 pt and turns full white once the card is focused.
struct TVCardLabel: ViewModifier {
    var focused: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: focused ? (CardFocusTV.native ? 8.ui : 6) : 0)
            .opacity(focused ? 1 : 0.78)
            .flickAnimation(Motion.focus, value: focused)
    }
}
#endif
