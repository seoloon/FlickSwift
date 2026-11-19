import SwiftUI
import OSLog
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// The window around the player (`toggleFullscreen` and *Fullscreen on
/// play* in `PlayerView.tsx`; D13).
///
/// - macOS: the window is full screen while `PlayerModel.fullscreen` says
///   so, for this playback only. Leaving full screen by the green button
///   (or any other way) sets the flag back, so the button and double click
///   stay right. When the player closes, the window returns to what it was
///   when the player opened. The episodes that follow keep the window as it
///   is (`handoff`): the player stays on screen between them.
/// - iPhone: the player is always full screen and forced into landscape
///   while it is open; the orientation it found comes back on close. The
///   title starts at once, as everywhere: a load during the rotation is
///   fine, since mpv's picture follows its layer (`MPVResizeSync`, R-T16-2).
/// - iPad and tvOS: nothing to do.
struct PlayerFullscreen: ViewModifier {
    let model: PlayerModel

    #if os(macOS)
    @State private var window = WindowFullscreen()

    func body(content: Content) -> some View {
        content
            .background(WindowReader { window.attach($0, model: model) })
            .onChange(of: model.fullscreen) { _, on in window.apply(on) }
            .onDisappear { window.restore() }
    }
    #elseif os(iOS)
    @State private var lock = LandscapeLock()

    func body(content: Content) -> some View {
        content
            .background(WindowReader { lock.engage($0) })
            .onDisappear { lock.release() }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

private let log = Logger(subsystem: "com.seoloon.flick", category: "player")

#if os(macOS)

/// What `WindowFullscreen` needs of a window (`NSWindow`; a fake in tests).
/// It posts `NSWindow.didEnterFullScreenNotification` /
/// `didExitFullScreenNotification` as it goes in or out.
@MainActor
protocol FullscreenWindow: AnyObject {
    var isFullScreen: Bool { get }
    func toggleFullScreen()
}

extension NSWindow: FullscreenWindow {
    var isFullScreen: Bool { styleMask.contains(.fullScreen) }
    func toggleFullScreen() { toggleFullScreen(nil) }
}

/// Keeps one window's full screen and `PlayerModel.fullscreen` in step.
@MainActor
final class WindowFullscreen {
    private weak var window: (any FullscreenWindow)?
    private weak var model: PlayerModel?
    /// Full screen when the player opened: how the window is given back.
    private var before: Bool?
    /// A change this player asked for is under way; AppKit ignores another.
    private var changing = false
    /// The player closed during a change (M3): the window is given back
    /// once that change ends. Meanwhile this object keeps itself alive
    /// (the view that owned it is gone).
    private var restoring: WindowFullscreen?
    /// AppKit refuses a toggle without a word (a window that is not key, a
    /// space change under way): with no transition by then, the flag goes
    /// back to what the window is.
    private static let refusedAfter = Duration.seconds(3)
    private var asks = 0
    private var observers: [NSObjectProtocol] = []

    /// The player's window is known: note how it is, follow it, then apply
    /// what the player wants (*Fullscreen on play*).
    func attach(_ window: (any FullscreenWindow)?, model: PlayerModel) {
        guard let window, window !== self.window else { return }
        stopObserving()
        self.window = window
        self.model = model
        if before == nil {
            let full = window.isFullScreen
            before = full
            // Already full screen (the user's choice): the button says so.
            if full { model.fullscreen = true }
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.follow() }
            })
        }
        apply(model.fullscreen)
    }

    /// The window finished going in or out, by this player or by the user
    /// (the green button, Escape in the menu bar, Mission Control): the
    /// player's flag follows the window.
    private func follow() {
        changing = false
        if restoring != nil { return giveBack() }
        guard let window, let model else { return }
        let full = window.isFullScreen
        log.info("player window: full screen \(full)")
        if model.fullscreen != full { model.fullscreen = full }
    }

    func apply(_ on: Bool) {
        guard let window, !changing, restoring == nil, window.isFullScreen != on else { return }
        changing = true
        asks += 1
        let ask = asks
        window.toggleFullScreen()
        Task { [weak self] in
            try? await Task.sleep(for: Self.refusedAfter)
            guard let self, self.changing, self.asks == ask else { return }
            log.info("player window: full screen \(on) not taken")
            self.follow()
        }
    }

    /// The player closes: the window goes back to how it was. AppKit
    /// ignores a toggle during a transition, so one under way is waited for
    /// (its end, or `refusedAfter`) before giving the window back.
    func restore() {
        model = nil
        guard changing else { return giveBack() }
        restoring = self
    }

    private func giveBack() {
        stopObserving()
        restoring = nil
        guard let window, let before, window.isFullScreen != before else { return }
        log.info("player closed: window full screen back to \(before)")
        window.toggleFullScreen()
    }

    private func stopObserving() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }
}

/// Reports the window a view is in (and any later one).
private struct WindowReader: NSViewRepresentable {
    var changed: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.changed = changed
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) { probe.changed = changed }

    final class Probe: NSView {
        var changed: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            changed(window)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

#elseif os(iOS)

/// The orientations the app allows now (`FlickAppDelegate`): landscape
/// only while the player is open on an iPhone, else what Info.plist lists.
@MainActor
enum PlayerOrientation {
    static var lock: UIInterfaceOrientationMask?
}

/// Forces an iPhone into landscape while the player is open, and gives the
/// orientation it found back on close. iPad is left alone. Playback never
/// waits on it (I2): the title starts with the screen.
@MainActor
final class LandscapeLock {
    private weak var scene: UIWindowScene?
    private var before: UIInterfaceOrientation?

    func engage(_ window: UIWindow?) {
        guard scene == nil, UIDevice.current.userInterfaceIdiom == .phone, let scene = window?.windowScene else { return }
        self.scene = scene
        before = scene.effectiveGeometry.interfaceOrientation
        PlayerOrientation.lock = .landscape
        update(scene, to: .landscape)
    }

    func release() {
        guard let scene else { return }
        self.scene = nil
        PlayerOrientation.lock = nil
        let back: UIInterfaceOrientationMask = switch before {
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .portraitUpsideDown: .portraitUpsideDown
        default: .portrait
        }
        update(scene, to: back)
    }

    private func update(_ scene: UIWindowScene, to mask: UIInterfaceOrientationMask) {
        for window in scene.windows {
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
        }
        // During the cover's presentation iOS can answer that the controller
        // does not support the mask yet; the lock above still rotates the
        // scene once the supported orientations are read again.
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            log.info("orientation \(mask.rawValue) request: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Reports the window a view is in (and any later one).
private struct WindowReader: UIViewRepresentable {
    var changed: (UIWindow?) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.changed = changed
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.changed = changed }

    final class Probe: UIView {
        var changed: (UIWindow?) -> Void = { _ in }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            changed(window)
        }
    }
}

#endif
