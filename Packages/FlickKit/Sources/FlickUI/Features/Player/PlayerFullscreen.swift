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
///   title only starts once the window is landscape (or after
///   `LandscapeLock.waitAtMost`): mpv sizes its swapchain from the layer
///   when the video loads and does not follow a later resize, so a load
///   during the rotation drew a picture of the wrong size.
/// - iPad and tvOS: nothing to do.
struct PlayerFullscreen: ViewModifier {
    let model: PlayerModel

    /// The screen leaves `PlayerModel.start` to this modifier (iPhone).
    static var startsPlayback: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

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
            .background(WindowReader(changed: { lock.engage($0, then: model.start) }, resized: lock.resized))
            .onDisappear { lock.release() }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

private let log = Logger(subsystem: "com.seoloon.flick", category: "player")

#if os(macOS)

/// Keeps one window's full screen and `PlayerModel.fullscreen` in step.
@MainActor
final class WindowFullscreen {
    private weak var window: NSWindow?
    private weak var model: PlayerModel?
    /// Full screen when the player opened: how the window is given back.
    private var before: Bool?
    /// A change this player asked for is under way; AppKit ignores another.
    private var changing = false
    /// AppKit refuses a toggle without a word (a window that is not key, a
    /// space change under way): with no transition by then, the flag goes
    /// back to what the window is.
    private static let refusedAfter = Duration.seconds(3)
    private var asks = 0
    private var observers: [NSObjectProtocol] = []

    private static func isFull(_ window: NSWindow) -> Bool { window.styleMask.contains(.fullScreen) }

    /// The player's window is known: note how it is, follow it, then apply
    /// what the player wants (*Fullscreen on play*).
    func attach(_ window: NSWindow?, model: PlayerModel) {
        guard let window, window !== self.window else { return }
        stopObserving()
        self.window = window
        self.model = model
        if before == nil {
            let full = Self.isFull(window)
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
        guard let window, let model else { return }
        let full = Self.isFull(window)
        log.info("player window: full screen \(full)")
        if model.fullscreen != full { model.fullscreen = full }
    }

    func apply(_ on: Bool) {
        guard let window, !changing, Self.isFull(window) != on else { return }
        changing = true
        asks += 1
        let ask = asks
        window.toggleFullScreen(nil)
        Task { [weak self] in
            try? await Task.sleep(for: Self.refusedAfter)
            guard let self, self.changing, self.asks == ask else { return }
            log.info("player window: full screen \(on) not taken")
            self.follow()
        }
    }

    /// The player closes: the window goes back to how it was.
    func restore() {
        stopObserving()
        defer { model = nil }
        guard let window, let before, Self.isFull(window) != before else { return }
        log.info("player closed: window full screen back to \(before)")
        window.toggleFullScreen(nil)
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
/// orientation it found back on close. iPad is left alone.
@MainActor
final class LandscapeLock {
    /// A refused rotation never holds the title back longer than this.
    static let waitAtMost = Duration.seconds(1.5)

    private weak var scene: UIWindowScene?
    private var before: UIInterfaceOrientation?
    /// Called once, when the player's view is landscape (or after `waitAtMost`).
    private var ready: (() -> Void)?

    func engage(_ window: UIWindow?, then ready: @escaping () -> Void) {
        guard scene == nil, UIDevice.current.userInterfaceIdiom == .phone, let scene = window?.windowScene else { return }
        self.scene = scene
        self.ready = ready
        before = scene.effectiveGeometry.interfaceOrientation
        PlayerOrientation.lock = .landscape
        update(scene, to: .landscape)
        if let size = window?.bounds.size { resized(size) }
        Task { [weak self] in
            try? await Task.sleep(for: Self.waitAtMost)
            self?.go()
        }
    }

    /// The player's view took a new size: landscape lets the title start.
    func resized(_ size: CGSize) {
        if size.width > size.height { go() }
    }

    private func go() {
        let ready = self.ready
        self.ready = nil
        ready?()
    }

    func release() {
        ready = nil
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

/// Reports the window a view is in (and any later one), and its size.
private struct WindowReader: UIViewRepresentable {
    var changed: (UIWindow?) -> Void
    var resized: (CGSize) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.changed = changed
        probe.resized = resized
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.changed = changed
        probe.resized = resized
    }

    final class Probe: UIView {
        var changed: (UIWindow?) -> Void = { _ in }
        var resized: (CGSize) -> Void = { _ in }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            changed(window)
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            resized(bounds.size)
        }
    }
}

#endif
