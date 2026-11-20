#if os(macOS)
import AppKit
import OSLog

/// What `MiniPlayerWindow` needs of a window (`NSWindow`; a fake in tests).
@MainActor
protocol MiniPlayerHost: FullscreenWindow {
    var frame: CGRect { get }
    /// The visible area of the window's screen (menu bar and Dock left out).
    var screenFrame: CGRect? { get }
    /// The visible areas of every connected screen.
    var screenFrames: [CGRect] { get }
    var level: NSWindow.Level { get set }
    var minSize: CGSize { get set }
    /// The close / minimise / zoom buttons.
    var showsWindowButtons: Bool { get set }
    var isZoomed: Bool { get }
    func place(_ frame: CGRect)
    func zoom()
    func bringToFront()
}

extension NSWindow: MiniPlayerHost {
    var screenFrame: CGRect? { (screen ?? NSScreen.main)?.visibleFrame }
    var screenFrames: [CGRect] { NSScreen.screens.map(\.visibleFrame) }

    var showsWindowButtons: Bool {
        get { !(standardWindowButton(.closeButton)?.isHidden ?? false) }
        set {
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                standardWindowButton(kind)?.isHidden = !newValue
            }
        }
    }

    func place(_ frame: CGRect) { setFrame(frame, display: true, animate: true) }
    func zoom() { zoom(nil) }

    func bringToFront() {
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// The macOS mini player: the desktop's `window_pip`
/// (`DESK/app/src/commands/system.rs`). The whole window shrinks to a small
/// video, always on top (`.floating`), in the bottom-right corner of its
/// screen; it moves by dragging it and resizes by its edges. Back, it takes
/// its size, place and state again, full screen included. It works with any
/// engine (D15): mpv's picture follows its layer (`MPVResizeSync`).
///
/// A full-screen window leaves full screen first (through
/// `WindowFullscreen`, so `PlayerModel.fullscreen` follows), then shrinks.
@MainActor
final class MiniPlayerWindow {
    /// Where the window goes.
    enum Placement: Equatable {
        /// The mini player's corner.
        case mini
        /// The frame it had before.
        case restored(CGRect)
    }

    /// The desktop's numbers: 24 % of the screen's width, from 256 to 640,
    /// 16:9, 24 from the edges.
    static let widthShare: CGFloat = 0.24
    static let minWidth: CGFloat = 256
    static let maxWidth: CGFloat = 640
    static let margin: CGFloat = 24
    /// The smallest the mini player can be resized to (`PIP_MIN_WIDTH`, 16:9).
    static var minSize: CGSize { CGSize(width: minWidth, height: minWidth * 9 / 16) }
    /// AppKit refuses to leave full screen without a word: the mini player
    /// is given up after this long.
    static let refusedAfter = Duration.seconds(3)

    /// The window's frame for `placement` on a screen whose visible area is
    /// `screen` (AppKit coordinates, origin bottom left). A frame given back
    /// goes back where it was (the desktop's `set_position`), on whichever
    /// connected screen (`screens`) shows it; only when none does is it
    /// centred on `screen`, same size.
    static func frame(for placement: Placement, screen: CGRect, screens: [CGRect] = []) -> CGRect {
        switch placement {
        case .mini:
            let width = min(max(screen.width * widthShare, minWidth), maxWidth).rounded()
            let height = (width * 9 / 16).rounded(.down)
            return CGRect(x: screen.maxX - width - margin, y: screen.minY + margin, width: width, height: height)
        case .restored(let frame):
            if ([screen] + screens).contains(where: { $0.intersects(frame) }) { return frame }
            let size = CGSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
            return CGRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
    }

    /// How the window was before it shrank.
    private struct Saved {
        var frame: CGRect
        var level: NSWindow.Level
        var minSize: CGSize
        var buttons: Bool
        var zoomed: Bool
        var fullscreen: Bool
    }

    let fullscreen: WindowFullscreen
    private weak var window: (any MiniPlayerHost)?
    private weak var model: PlayerModel?
    private var saved: Saved?
    /// Entering from full screen: waiting for full screen to be left.
    private var leaving = false
    /// Back to the full player while full screen was still being left
    /// (AppKit ignores a toggle mid-transition): full screen again once the
    /// exit ends.
    private var reenter = false
    private var asks = 0
    private var observer: NSObjectProtocol?
    private let log = Logger(subsystem: "com.seoloon.flick", category: "player")

    init(fullscreen: WindowFullscreen) {
        self.fullscreen = fullscreen
    }

    /// The player's window is known (after `WindowFullscreen.attach`).
    func attach(_ window: (any MiniPlayerHost)?, model: PlayerModel) {
        guard let window, window !== self.window else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        self.window = window
        self.model = model
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fullscreenLeft() }
        }
        if model.miniPlayer { apply(true) }
    }

    /// `PlayerModel.miniPlayer` changed.
    func apply(_ on: Bool) {
        if on { enter() } else { leave() }
    }

    /// The player closes: the window takes its frame, level and buttons
    /// back. Full screen is `WindowFullscreen.restore`'s: as when the player opened.
    func restore() {
        leaving = false
        reenter = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        giveBack(fullscreen: false)
        model = nil
    }

    private func enter() {
        guard let window, saved == nil, !leaving else { return }
        if reenter {
            // Mini player again before the exit ended: shrink once it does.
            reenter = false
            leaving = true
            return
        }
        guard window.isFullScreen else { return shrink(fromFullscreen: false) }
        leaving = true
        asks += 1
        let ask = asks
        model?.fullscreen = false
        fullscreen.apply(false)
        Task { [weak self] in
            try? await Task.sleep(for: Self.refusedAfter)
            guard let self, self.leaving || self.reenter, self.asks == ask else { return }
            self.log.info("mini player: full screen not left, staying in the full player")
            if self.reenter, self.window?.isFullScreen == true { self.model?.fullscreen = true }
            self.leaving = false
            self.reenter = false
            self.model?.miniPlayer = false
        }
    }

    private func fullscreenLeft() {
        if reenter {
            reenter = false
            // After `WindowFullscreen` has seen the exit too (its own
            // observer): only then does it take a new toggle.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.model?.fullscreen = true
                self.fullscreen.apply(true)
            }
            return
        }
        guard leaving else { return }
        leaving = false
        shrink(fromFullscreen: true)
    }

    private func shrink(fromFullscreen: Bool) {
        guard let window, saved == nil else { return }
        saved = Saved(frame: window.frame, level: window.level, minSize: window.minSize, buttons: window.showsWindowButtons,
                      zoomed: !fromFullscreen && window.isZoomed, fullscreen: fromFullscreen)
        window.level = .floating
        window.minSize = Self.minSize
        window.showsWindowButtons = false
        let target = Self.frame(for: .mini, screen: window.screenFrame ?? window.frame)
        log.info("mini player: \(Int(target.width))x\(Int(target.height)) at \(Int(target.minX)),\(Int(target.minY))")
        window.place(target)
    }

    private func leave() {
        if leaving {
            // Still leaving full screen: nothing shrank; full screen comes
            // back once the exit ends (`fullscreenLeft`).
            leaving = false
            reenter = true
            return
        }
        giveBack(fullscreen: true)
    }

    private func giveBack(fullscreen again: Bool) {
        guard let window, let saved else { return }
        self.saved = nil
        window.level = saved.level
        window.minSize = saved.minSize
        window.showsWindowButtons = saved.buttons
        if saved.zoomed {
            // Zoomed straight from the small window (the desktop's macOS case).
            if !window.isZoomed { window.zoom() }
        } else {
            window.place(Self.frame(for: .restored(saved.frame), screen: window.screenFrame ?? saved.frame, screens: window.screenFrames))
        }
        log.info("mini player: back to \(Int(window.frame.width))x\(Int(window.frame.height)), full screen \(again && saved.fullscreen)")
        if again && saved.fullscreen {
            model?.fullscreen = true
            fullscreen.apply(true)
        }
        window.bringToFront()
    }
}
#endif
