import SwiftUI
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The picture: hosts the engine's `videoLayer` (mpv's `MPVMetalLayer` or the
/// `AVPlayerLayer`) as a sublayer, sized to the view in pixels. A new engine
/// (a fallback to mpv, a switch to AVPlayer for PiP or AirPlay) brings a new
/// layer, which replaces the old one here. Every layer change runs on the
/// main thread, without implicit animation.
///
/// - iOS / tvOS: the hosting view takes `contentScaleFactor =
///   traitCollection.displayScale` (a Metal-backed view keeps 1 otherwise,
///   and mpv's drawable came out about 1×1: spike).
/// - macOS: the layer's `contentsScale` follows the window's backing scale.
///
/// `onWindow` gives the window it is in (tvOS: *Match frame rate and dynamic
/// range* sets the window's display criteria).
struct PlayerSurface {
    var layer: CALayer?
    #if os(macOS)
    var onWindow: (NSWindow?) -> Void = { _ in }
    #else
    var onWindow: (UIWindow?) -> Void = { _ in }
    #endif
}

@MainActor
private func place(_ layer: CALayer, in bounds: CGRect, scale: CGFloat) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.frame = bounds
    layer.contentsScale = scale
    if let metal = layer as? CAMetalLayer, bounds.width > 1, bounds.height > 1 {
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
    CATransaction.commit()
}

/// Puts `new` in `host` in place of `old`. The old layer is only removed if
/// it is still ours: another window may have taken it since (D8).
@MainActor
private func swap(_ old: CALayer?, for new: CALayer?, in host: CALayer) {
    guard old !== new else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if let old, old.superlayer === host { old.removeFromSuperlayer() }
    if let new { host.addSublayer(new) }
    CATransaction.commit()
}

#if os(macOS)
extension PlayerSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> VideoHostView {
        let view = VideoHostView()
        view.onWindow = onWindow
        view.show(layer)
        return view
    }

    func updateNSView(_ view: VideoHostView, context: Context) {
        view.onWindow = onWindow
        view.show(layer)
    }

    static func dismantleNSView(_ view: VideoHostView, coordinator: ()) {
        view.show(nil)
    }
}

final class VideoHostView: NSView {
    private var video: CALayer?
    var onWindow: (NSWindow?) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: CALayer?) {
        // SwiftUI updates the view on every change of the screen around it:
        // the same layer is already placed, and resizes come through `layout`.
        guard let host = layer, new !== video else { return }
        swap(video, for: new, in: host)
        video = new
        relayout()
    }

    override func layout() {
        super.layout()
        relayout()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        relayout()
        onWindow(window)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        relayout()
    }

    private func relayout() {
        guard let video else { return }
        place(video, in: bounds, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }
}
#else
extension PlayerSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> VideoHostView {
        let view = VideoHostView()
        view.onWindow = onWindow
        view.show(layer)
        return view
    }

    func updateUIView(_ view: VideoHostView, context: Context) {
        view.onWindow = onWindow
        view.show(layer)
    }

    static func dismantleUIView(_ view: VideoHostView, coordinator: ()) {
        view.show(nil)
    }
}

final class VideoHostView: UIView {
    private var video: CALayer?
    var onWindow: (UIWindow?) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: VideoHostView, _) in view.setNeedsLayout() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: CALayer?) {
        // As on macOS: the same layer is already placed, resizes come through `layoutSubviews`.
        guard new !== video else { return }
        swap(video, for: new, in: layer)
        video = new
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentScaleFactor = traitCollection.displayScale
        if let video { place(video, in: bounds, scale: contentScaleFactor) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        onWindow(window)
    }
}
#endif
