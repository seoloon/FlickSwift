#if os(macOS)
import SwiftUI
import AppKit

/// The player asks the title island to go with its controls, and in the mini player.
struct TitleIslandHiddenKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The desktop's title island (`TitleBar.tsx`, `MacControls`): the native
/// traffic lights are hidden and redrawn in a glass capsule at the window's
/// top right, grey while the window is in the background, their glyphs
/// under the pointer. Full screen has no traffic lights: one button leaves
/// it. The window keeps its native shape, shadow and resizing; ⌘W and ⌘M
/// still work (the buttons are hidden, not removed).
struct TitleIsland: View {
    /// Faded out (the player's hidden controls, Flick Frame); the native
    /// buttons stay hidden either way.
    var hidden: Bool
    @State private var window: NSWindow?
    @State private var fullscreen = false

    var body: some View {
        Group {
            if fullscreen { ExitFullScreen(window: window) } else { TrafficLights(window: window) }
        }
        .opacity(hidden ? 0 : 1)
        .offset(y: hidden ? -8 : 0)
        .animation(.easeOut(duration: 0.25), value: hidden)
        .allowsHitTesting(!hidden)
        .accessibilityHidden(hidden)
        .padding(.top, 10)
        .padding(.trailing, 10)
        .background(NativeLightsHider(onWindow: { window = $0 }, onFullscreen: { fullscreen = $0 }))
    }
}

private struct TrafficLights: View {
    var window: NSWindow?
    @Environment(\.appearsActive) private var active
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Light(glyph: .close, color: Color(red: 1, green: 0.373, blue: 0.341), lit: active || hovering, showsGlyph: hovering,
                  label: L("Close")) { window?.performClose(nil) }
            Light(glyph: .minimize, color: Color(red: 0.996, green: 0.737, blue: 0.18), lit: active || hovering, showsGlyph: hovering,
                  label: L("Minimize")) { window?.miniaturize(nil) }
            // Like the native green button: full screen, or zoom with Option held.
            Light(glyph: .zoom, color: Color(red: 0.157, green: 0.784, blue: 0.251), lit: active || hovering, showsGlyph: hovering,
                  label: L("Full Screen")) {
                if NSEvent.modifierFlags.contains(.option) { window?.zoom(nil) } else { window?.toggleFullScreen(nil) }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .flickGlass(in: Capsule())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

private struct Light: View {
    var glyph: LightGlyph.Kind
    var color: Color
    var lit: Bool
    var showsGlyph: Bool
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(lit ? color : Color.white.opacity(0.25))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5))
                .overlay {
                    Group {
                        if glyph == .zoom {
                            LightGlyph(kind: glyph).fill(Color.black.opacity(0.6))
                        } else {
                            LightGlyph(kind: glyph).stroke(Color.black.opacity(0.6), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .frame(width: 8, height: 8)
                    .opacity(showsGlyph ? 1 : 0)
                }
                .frame(width: 12, height: 12)
                .contentShape(Circle().inset(by: -3))
        }
        .buttonStyle(LightPress())
        .focusable(false)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct LightPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.25 : 0)
    }
}

/// The desktop's glyphs, drawn in its 8 × 8 view box.
private struct LightGlyph: Shape {
    enum Kind { case close, minimize, zoom }
    var kind: Kind

    func path(in rect: CGRect) -> Path {
        let k = rect.width / 8
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        switch kind {
        case .close:
            path.move(to: p(1.8, 1.8)); path.addLine(to: p(6.2, 6.2))
            path.move(to: p(6.2, 1.8)); path.addLine(to: p(1.8, 6.2))
        case .minimize:
            path.move(to: p(1.4, 4)); path.addLine(to: p(6.6, 4))
        case .zoom:
            path.addLines([p(1.5, 1.5), p(5.1, 1.5), p(1.5, 5.1)]); path.closeSubpath()
            path.addLines([p(6.5, 6.5), p(2.9, 6.5), p(6.5, 2.9)]); path.closeSubpath()
        }
        return path
    }
}

private struct ExitFullScreen: View {
    var window: NSWindow?
    @State private var hovering = false

    var body: some View {
        Button { window?.toggleFullScreen(nil) } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.75))
                .frame(width: 28, height: 28)
                .background(Circle().fill(.white.opacity(hovering ? 0.16 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .padding(4)
        .flickGlass(in: Capsule())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(L("Exit Full Screen"))
        .accessibilityLabel(L("Exit Full Screen"))
    }
}

/// Hides the window's own traffic lights, again whenever AppKit may bring
/// them back (full screen in and out, the window becoming key), and reports
/// the window and whether it is in full screen.
private struct NativeLightsHider: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void
    var onFullscreen: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onWindow = onWindow
        probe.onFullscreen = onFullscreen
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.onWindow = onWindow
        probe.onFullscreen = onFullscreen
    }

    final class Probe: NSView {
        var onWindow: (NSWindow?) -> Void = { _ in }
        var onFullscreen: (Bool) -> Void = { _ in }
        private var observers: [any NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
            onWindow(window)
            guard let window else { return }
            refresh(window)
            observers = [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification]
                .map { name in
                    NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self, let window = self.window else { return }
                            self.refresh(window)
                        }
                    }
                }
        }

        private func refresh(_ window: NSWindow) {
            window.showsWindowButtons = false
            onFullscreen(window.isFullScreen)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
#endif
