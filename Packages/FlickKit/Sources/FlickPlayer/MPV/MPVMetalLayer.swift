import Foundation
import Metal
import QuartzCore
import Synchronization

/// The layer mpv renders into (passed as `wid`, drawn by MoltenVK).
///
/// Fixes taken from the MPVKit demo (tag 1.1.0-n9.0.2):
/// - MoltenVK sets `drawableSize` to 1×1 to force a presentation to complete,
///   which flickers and can leave the drawable stuck at 1×1
///   (https://github.com/mpv-player/mpv/pull/13651): such sizes are ignored.
/// - `wantsExtendedDynamicRangeContent` only switches the screen to EDR when set
///   on the main thread, and mpv sets it from its render thread when
///   `target-colorspace-hint` is on: the setter hops to the main thread.
///   (The property does not exist on tvOS.)
///
/// Added by the spike: on the macOS 27 / iOS 27 SDKs, Core Animation aborts the
/// process (`CA_ABORT_ON_NON_MAIN_THREAD_TRANSACTION_PUSH`) when a layer in the
/// window's tree is changed from another thread, and MoltenVK configures the
/// layer from mpv's `vo` thread when it creates the swapchain
/// (`MVKSwapchain::initCAMetalLayer`: `setMinificationFilter:` first). Every
/// setter MoltenVK uses therefore runs on the main thread, synchronously.
/// Consequence for the engine: the main thread must never wait on mpv's `vo`
/// thread (no blocking mpv call on the main thread), or the two deadlock.
///
/// Added by Task 16's fix round (R-T16-2): mpv reads `drawableSize` only when
/// its VO is configured, so each change of it is reported
/// (`onDrawableSizeChange`) and `MPVEngine` makes the VO read it again
/// (`MPVResizeSync`).
///
/// `@unchecked Sendable`: mpv's threads use the layer by design; every change
/// they make is funnelled to the main thread here.
public final class MPVMetalLayer: CAMetalLayer, @unchecked Sendable {
    /// Runs `body` on the main thread, waiting for it when called from elsewhere.
    private static func onMain(_ body: @Sendable () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.sync(execute: body) }
    }

    /// MoltenVK marks the layer on every present (`vkQueuePresentKHR`): forwarded
    /// to the main thread without waiting, so a frame never blocks on it.
    override public func setNeedsDisplay(_ rect: CGRect) {
        if Thread.isMainThread {
            super.setNeedsDisplay(rect)
        } else {
            // The class is `@unchecked Sendable` by design (see above) and the
            // call is funnelled to the main thread; Release's region analysis
            // still cannot see that through the `CALayer` base class.
            nonisolated(unsafe) let layer = self
            DispatchQueue.main.async { layer.setSuperNeedsDisplay(rect) }
        }
    }

    override public var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            guard Int(newValue.width) > 1 && Int(newValue.height) > 1 else { return }
            Self.onMain {
                let old = self.drawableSize
                self.setSuperDrawableSize(newValue)
                if self.drawableSize != old { self.onDrawableSizeChange?() }
            }
        }
    }

    override public var minificationFilter: CALayerContentsFilter {
        get { super.minificationFilter }
        set { Self.onMain { self.setSuperMinificationFilter(newValue) } }
    }

    override public var magnificationFilter: CALayerContentsFilter {
        get { super.magnificationFilter }
        set { Self.onMain { self.setSuperMagnificationFilter(newValue) } }
    }

    override public var contentsGravity: CALayerContentsGravity {
        get { super.contentsGravity }
        set { Self.onMain { self.setSuperContentsGravity(newValue) } }
    }

    override public var isOpaque: Bool {
        get { super.isOpaque }
        set { Self.onMain { self.setSuperOpaque(newValue) } }
    }

    override public var device: (any MTLDevice)? {
        get { super.device }
        set { Self.onMain { self.setSuperDevice(newValue) } }
    }

    override public var pixelFormat: MTLPixelFormat {
        get { super.pixelFormat }
        set { Self.onMain { self.setSuperPixelFormat(newValue) } }
    }

    override public var framebufferOnly: Bool {
        get { super.framebufferOnly }
        set { Self.onMain { self.setSuperFramebufferOnly(newValue) } }
    }

    override public var maximumDrawableCount: Int {
        get { super.maximumDrawableCount }
        set { Self.onMain { self.setSuperMaximumDrawableCount(newValue) } }
    }

    override public var colorspace: CGColorSpace? {
        get { super.colorspace }
        set { Self.onMain { self.setSuperColorspace(newValue) } }
    }

    #if os(macOS)
    override public var displaySyncEnabled: Bool {
        get { super.displaySyncEnabled }
        set { Self.onMain { self.setSuperDisplaySyncEnabled(newValue) } }
    }
    #endif

    #if !os(tvOS)
    override public var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set { Self.onMain { self.setSuperEDR(newValue) } }
    }

    override public var edrMetadata: CAEDRMetadata? {
        get { super.edrMetadata }
        set {
            nonisolated(unsafe) let metadata = newValue
            Self.onMain { self.setSuperEDRMetadata(metadata) }
        }
    }
    #endif

    // `super` cannot be captured by the closures above: one forwarder per property.
    private func setSuperNeedsDisplay(_ rect: CGRect) { super.setNeedsDisplay(rect) }
    private func setSuperDrawableSize(_ value: CGSize) { super.drawableSize = value }
    private func setSuperMinificationFilter(_ value: CALayerContentsFilter) { super.minificationFilter = value }
    private func setSuperMagnificationFilter(_ value: CALayerContentsFilter) { super.magnificationFilter = value }
    private func setSuperContentsGravity(_ value: CALayerContentsGravity) { super.contentsGravity = value }
    private func setSuperOpaque(_ value: Bool) { super.isOpaque = value }
    private func setSuperDevice(_ value: (any MTLDevice)?) { super.device = value }
    private func setSuperPixelFormat(_ value: MTLPixelFormat) { super.pixelFormat = value }
    private func setSuperFramebufferOnly(_ value: Bool) { super.framebufferOnly = value }
    private func setSuperMaximumDrawableCount(_ value: Int) { super.maximumDrawableCount = value }
    private func setSuperColorspace(_ value: CGColorSpace?) { super.colorspace = value }
    #if os(macOS)
    private func setSuperDisplaySyncEnabled(_ value: Bool) { super.displaySyncEnabled = value }
    #endif
    #if !os(tvOS)
    private func setSuperEDR(_ value: Bool) { super.wantsExtendedDynamicRangeContent = value }
    private func setSuperEDRMetadata(_ value: CAEDRMetadata?) { super.edrMetadata = value }
    #endif

    deinit {
        Self.sizeObservers.withLock { $0[ObjectIdentifier(self)] = nil }
    }
}

extension MPVMetalLayer {
    /// Called on the main thread, without waiting, when `drawableSize` takes
    /// a new value (from the view hosting the layer, or MoltenVK). Set by
    /// `MPVEngine` before mpv draws.
    var onDrawableSizeChange: (@Sendable () -> Void)? {
        get { Self.sizeObservers.withLock { $0[ObjectIdentifier(self)] } }
        set { Self.sizeObservers.withLock { $0[ObjectIdentifier(self)] = newValue } }
    }

    /// Kept outside the instances, in an extension: declared in the class
    /// body (stored or computed), the hook made Swift 6.4's region analysis
    /// reject `self` in `setNeedsDisplay`'s main-queue closure ("sending
    /// 'self' risks causing data races"), though the class is `Sendable`.
    /// Each layer's entry goes with it (`deinit`).
    fileprivate static let sizeObservers = Mutex<[ObjectIdentifier: @Sendable () -> Void]>([:])
}
