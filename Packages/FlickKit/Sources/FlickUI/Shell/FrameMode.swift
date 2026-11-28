import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Flick Frame on macOS and iPad (`lib/mode.ts`): TV mode over the same
/// data as the desktop layout, entered and left by `AppModel.toggleFrame`.
/// tvOS is always in it (`Shell`).
enum FrameMode {
    /// Whether Flick Frame can be turned on and off here: macOS and iPad.
    /// An iPhone keeps its tab bar; tvOS never leaves it.
    @MainActor static var available: Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    /// How long the pointer stays without a real move before it hides (macOS).
    static let cursorIdle = Duration.milliseconds(2500)

    /// Port of `fullscreenSized`: returns once `full()` holds, checked now
    /// and after each of `changes` (the window's resizes: going full screen
    /// resizes it in steps, and not right when asked). Gives up after `cap`
    /// (full screen refused, or a size that never matches exactly).
    @MainActor
    static func fullscreenSized(cap: Duration = .milliseconds(1500), clock: any Clock<Duration>, changes: AsyncStream<Void>, full: @MainActor () -> Bool) async {
        guard !full() else { return }
        // `true` for a change, `false` once the cap is reached.
        let (events, event) = AsyncStream<Bool>.makeStream()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                do { try await clock.sleep(for: cap) } catch { return }
                event.yield(false)
            }
            group.addTask {
                for await _ in changes { event.yield(true) }
            }
            for await changed in events {
                if !changed || full() { break }
            }
            group.cancelAll()
        }
    }
}

/// What entering and leaving Flick Frame does to the window: the app's
/// (`system`), or a stand-in (tests).
struct FrameWindow {
    /// The main window into or out of full screen, when it is not so
    /// already (macOS). Nothing on iPad: `FrameShell` hides the status bar.
    var setFullscreen: @MainActor (Bool) -> Void
    /// Returns once the window has the whole screen, or after the cap.
    var sized: @MainActor () async -> Void
    /// Returns once the app has a main window, or after `windowWait`
    /// (Start in Flick Frame runs as the app starts).
    var ready: @MainActor () async -> Void = {}

    /// How long Start in Flick Frame waits for the first window.
    static let windowWait = Duration.seconds(3)

    @MainActor static var system: FrameWindow {
        #if os(macOS)
        FrameWindow(setFullscreen: { on in
            guard let window = mainWindow, window.isFullScreen != on else { return }
            window.toggleFullScreen(nil)
        }, sized: {
            await waitFor([NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification]) { fillsScreen }
        }, ready: {
            await waitFor([NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification], cap: windowWait) { mainWindow != nil }
        })
        #else
        FrameWindow(setFullscreen: { _ in }, sized: {})
        #endif
    }

    #if os(macOS)
    @MainActor private static var mainWindow: NSWindow? {
        NSApp?.mainWindow ?? NSApp?.keyWindow ?? NSApp?.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    /// The main window has its screen's size (a point of rounding allowed);
    /// no window, nothing to wait for.
    @MainActor private static var fillsScreen: Bool {
        guard let window = mainWindow, let screen = window.screen else { return true }
        return abs(window.frame.width - screen.frame.width) <= 1 && abs(window.frame.height - screen.frame.height) <= 1
    }

    /// `FrameMode.fullscreenSized` over the windows' `names` notifications.
    @MainActor private static func waitFor(_ names: [Notification.Name], cap: Duration = .milliseconds(1500), until done: @MainActor () -> Bool) async {
        let (changes, change) = AsyncStream<Void>.makeStream()
        let observers = observe(names, change)
        defer {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            change.finish()
        }
        await FrameMode.fullscreenSized(cap: cap, clock: ContinuousClock(), changes: changes, full: done)
    }

    /// Outside the main actor: AppKit calls these observers itself.
    private nonisolated static func observe(_ names: [Notification.Name], _ change: AsyncStream<Void>.Continuation) -> [any NSObjectProtocol] {
        names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in change.yield() }
        }
    }
    #endif
}

#if os(macOS)
/// In Flick Frame the pointer hides after `FrameMode.cursorIdle` without a
/// real move (`showCursorThenHide`); the system shows it again on the next
/// move, and on leaving Flick Frame.
struct HidesIdleCursor: ViewModifier {
    @State private var moves = 0
    @State private var at: CGPoint?

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                // Scrolling under a still pointer moves nothing: only a real move restarts the wait.
                guard case .active(let point) = phase, point != at else { return }
                at = point
                moves &+= 1
            }
            .task(id: moves) {
                do { try await Task.sleep(for: FrameMode.cursorIdle) } catch { return }
                NSCursor.setHiddenUntilMouseMoves(true)
            }
            .onDisappear { NSCursor.setHiddenUntilMouseMoves(false) }
    }
}

/// The menu bar's View › Flick Frame (⇧⌘F): the desktop's Menu key, which
/// Apple keyboards lack. Installed by the app (`FlickApp`).
public struct FrameCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("Flick Frame")) { Task { await AppModel.shared.toggleFrame() } }
                .keyboardShortcut("f", modifiers: [.shift, .command])
        }
    }
}
#endif
