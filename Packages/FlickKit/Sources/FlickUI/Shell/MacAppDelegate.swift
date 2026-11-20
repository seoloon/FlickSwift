#if os(macOS)
import AppKit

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
}
#endif
