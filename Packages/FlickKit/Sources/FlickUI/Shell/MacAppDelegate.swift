#if os(macOS)
import AppKit
import OSLog

/// The app's AppKit delegate (macOS): quitting waits, a few seconds at
/// most, for the Stop report of the title playing (`AppModel.prepareToQuit`),
/// so the server keeps the resume point of a title closed by quitting.
/// Installed by the app with `@NSApplicationDelegateAdaptor`.
public final class FlickMacAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let app = AppModel.shared
        Task { @MainActor in
            await app.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        WindowFit.start()
    }
}

/// A window wider or taller than its screen comes back inside it: TestFlight
/// 1.0 (3) opened, and left Flick Frame, 2744 pt wide on a 1440 pt screen
/// (probably Home's loading skeleton, seven cards wide, since fixed). Checked
/// when a window becomes main and when it leaves full screen; what the
/// content asks for is logged, so a cause inside the content shows.
@MainActor
enum WindowFit {
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "window")
    private static var observers: [any NSObjectProtocol] = []

    static func start() {
        guard observers.isEmpty else { return }
        observers = [NSWindow.didBecomeMainNotification, NSWindow.didExitFullScreenNotification, NSWindow.didEndLiveResizeNotification]
            .map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                    let window = note.object as? NSWindow
                    MainActor.assumeIsolated { if let window { fit(window) } }
                }
            }
    }

    /// The frame inside the screen's visible area, keeping its size where it fits.
    nonisolated static func fitted(_ frame: CGRect, in visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width), height = min(frame.height, visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.minY, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func fit(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), window.isVisible, window.canBecomeMain,
              let visible = window.screen?.visibleFrame else { return }
        let frame = window.frame
        guard frame.width > visible.width + 1 || frame.height > visible.height + 1 else { return }
        let fitting = window.contentView?.fittingSize ?? .zero
        log.error("window larger than its screen: \(Int(frame.width), privacy: .public)x\(Int(frame.height), privacy: .public) on \(Int(visible.width), privacy: .public)x\(Int(visible.height), privacy: .public); content min \(Int(window.contentMinSize.width), privacy: .public)x\(Int(window.contentMinSize.height), privacy: .public), fitting \(Int(fitting.width), privacy: .public)x\(Int(fitting.height), privacy: .public)")
        window.setFrame(fitted(frame, in: visible), display: true, animate: false)
    }
}
#endif
