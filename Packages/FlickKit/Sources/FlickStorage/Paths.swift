import Foundation

/// Where Flick keeps its files. The root is the app's Application Support
/// folder; tests pass a temporary one (`Paths(root: tmp)`).
public struct Paths: Sendable, Hashable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The Application Support folder of the running app.
    public static func applicationSupport() -> Paths {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return Paths(root: base.appendingPathComponent("Flick", isDirectory: true))
    }

    public var settings: URL { root.appendingPathComponent("settings.json") }
    public var servers: URL { root.appendingPathComponent("servers.json") }
    public var identity: URL { root.appendingPathComponent("identity.json") }
    public var cacheDatabase: URL { root.appendingPathComponent("cache.sqlite") }
    public var images: URL { root.appendingPathComponent("images", isDirectory: true) }
}
