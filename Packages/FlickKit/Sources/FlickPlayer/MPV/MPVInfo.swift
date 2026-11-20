import Foundation
import Libmpv
import FlickCore

/// What Settings › Advanced › About says of the engine: the desktop's
/// `libmpv` row (`about` in `DESK/app/src/commands/system.rs`), adapted:
/// MPVKit is linked into the app, so there is no library path, only versions.
public enum MPVInfo {
    /// The MPVKit release the package pins (`exact:`, D20).
    public static let kitVersion = "1.1.0-n9.0.2"

    /// `client API 2.5`, from the linked library.
    public static var clientAPI: String {
        let v = mpv_client_api_version()
        return "\(v >> 16).\(v & 0xFFFF)"
    }

    /// mpv's `mpv-version` (`mpv v0.41.0…`), `nil` when no core could be
    /// started. The property only exists once a core is initialised, so
    /// this starts a throwaway core with the player's safe init options (no
    /// Lua, ever: see `MPVOptions.initOptions`), no video and no audio
    /// output, off the main thread (`MPVHandle`), and destroys it there.
    /// Read once, then cached.
    public static func mpvVersion() async -> String? {
        if let known = cache.value { return known }
        let version: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: readVersion())
            }
        }
        cache.value = version
        return version
    }

    private static func readVersion() -> String? {
        let options = MPVOptions.initOptions(extra: [], fontsDir: nil) + [("vo", "null"), ("ao", "null")]
        guard let handle = try? MPVHandle.create(options: options), (try? handle.initialize()) != nil else { return nil }
        if case .string(let version)? = handle.property("mpv-version") { return version }
        return nil
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?
        var value: String? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}
