import Foundation
import OSLog
import FlickCore

/// Stable installation identity sent to servers (Jellyfin DeviceId, Plex
/// client identifier). Regenerating it would orphan server-side sessions.
public struct Identity: Hashable, Codable, Sendable {
    public var deviceId: String
    public var deviceName: String

    public init(deviceId: String, deviceName: String) {
        self.deviceId = deviceId
        self.deviceName = deviceName
    }
}

/// Small documents (`settings.json`, `servers.json`, `profiles.json`, `identity.json`): JSON
/// files written atomically, or `UserDefaults` values on tvOS (`Paths.Documents`).
/// A document that cannot be decoded is kept aside (`<name>.corrupt-<timestamp>`)
/// and replaced by the defaults; one that cannot be read right now is left
/// alone.
public final class Store: Sendable {
    public let paths: Paths
    private let backend: any DocumentBackend
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "storage")

    private static let settingsName = "settings.json"
    private static let serversName = "servers.json"
    private static let identityName = "identity.json"
    private static let profilesName = "profiles.json"

    public init(paths: Paths) throws {
        self.paths = paths
        switch paths.documents {
        case .folder(let root):
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            } catch {
                throw FlickError.storage(FlickCode.stoFile.tag("Flick cannot create its folder \(root.path) (\(error))."))
            }
            backend = FolderDocuments(root: root)
        case .userDefaults(let suite):
            let defaults: UserDefaults
            if let suite {
                guard let named = UserDefaults(suiteName: suite) else {
                    throw FlickError.storage(FlickCode.stoFile.tag("Flick cannot open its settings storage."))
                }
                defaults = named
            } else {
                defaults = .standard
            }
            backend = DefaultsDocuments(defaults: defaults)
        }
    }

    public func loadSettings() -> Settings {
        loadOrDefault(Self.settingsName, default: Settings())
    }

    public func saveSettings(_ settings: Settings) throws {
        try write(settings, to: Self.settingsName)
    }

    public func loadServers() -> [ServerDescriptor] {
        loadOrDefault(Self.serversName, default: [])
    }

    public func saveServers(_ servers: [ServerDescriptor]) throws {
        try write(servers, to: Self.serversName)
    }

    public func loadProfiles() -> ProfilesConfig {
        loadOrDefault(Self.profilesName, default: ProfilesConfig())
    }

    public func saveProfiles(_ config: ProfilesConfig) throws {
        try write(config, to: Self.profilesName)
    }

    /// The installation identity. It is generated once, only when the document
    /// is missing (or damaged: then kept aside first). An unreadable one
    /// throws instead: regenerating would orphan the server-side sessions.
    /// It stays out of backups: restored on another device, it would make
    /// both look like one to the servers.
    public func identity() throws -> Identity {
        do {
            if let found = try read(Identity.self, Self.identityName) {
                backend.keepOutOfBackups(Self.identityName)
                return found
            }
        } catch let failure as ReadFailure where failure.corrupt {
            backend.moveAside(Self.identityName)
        } catch let failure as ReadFailure {
            throw failure.error
        }
        let fresh = Identity(deviceId: UUID().uuidString.lowercased(), deviceName: Self.deviceName())
        try write(fresh, to: Self.identityName)
        backend.keepOutOfBackups(Self.identityName)
        return fresh
    }

    // MARK: Documents

    /// Any other document (`downloads.json`): `value` when it is missing,
    /// damaged (then kept aside) or cannot be read right now.
    public func loadDocument<T: Codable>(_ name: String, default value: T) -> T {
        loadOrDefault(name, default: value)
    }

    /// Writes any other document (`downloads.json`) atomically.
    public func saveDocument<T: Codable>(_ value: T, as name: String) throws(FlickError) {
        do {
            try write(value, to: name)
        } catch let error as FlickError {
            throw error
        } catch {
            throw DocumentFailure.write("write", error)
        }
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T? {
        guard let data = try backend.read(name) else { return nil }
        do {
            return try JSONStore.decoder.decode(T.self, from: data)
        } catch {
            throw ReadFailure(error: .storage(FlickCode.stoFile.tag("Flick cannot read \(backend.describe(name)) (\(error)). If the file is damaged, delete it to start from the defaults.")), corrupt: true)
        }
    }

    /// Never crash on a damaged document: keep it aside, start from the
    /// defaults. One that cannot be read right now is left as it is.
    private func loadOrDefault<T: Decodable>(_ name: String, default value: T) -> T {
        do {
            return try read(T.self, name) ?? value
        } catch let failure as ReadFailure where failure.corrupt {
            Self.log.error("\(name, privacy: .public) is damaged, kept aside: \(failure.error.message, privacy: .public)")
            backend.moveAside(name)
            return value
        } catch {
            let message = (error as? ReadFailure)?.error.message ?? String(describing: error)
            Self.log.error("\(name, privacy: .public) cannot be read, using the defaults without touching it: \(message, privacy: .public)")
            return value
        }
    }

    private func write<T: Encodable>(_ value: T, to name: String) throws {
        let data: Data
        do { data = try JSONStore.encoder.encode(value) } catch { throw DocumentFailure.write("encode the data of", error) }
        try backend.write(data, name)
    }

    private static func deviceName() -> String {
        let host = ProcessInfo.processInfo.hostName
        return host.isEmpty || host == "localhost" ? "Flick" : host
    }
}

/// A document that could not be read; `corrupt` when its bytes are there but do not decode.
struct ReadFailure: Error {
    var error: FlickError
    var corrupt: Bool
}

enum DocumentFailure {
    static func write(_ what: String, _ error: any Error) -> FlickError {
        .storage(FlickCode.stoFile.tag("Flick could not \(what) its data file (\(error)). Check the disk space and the folder's permissions."))
    }
}

/// Where `Store` keeps its documents' bytes.
protocol DocumentBackend: Sendable {
    /// `nil` when the document does not exist; throws `ReadFailure` when it cannot be read.
    func read(_ name: String) throws -> Data?
    func write(_ data: Data, _ name: String) throws
    /// Keeps a damaged document aside, out of the way of the next write.
    func moveAside(_ name: String)
    /// Leaves the document out of device backups.
    func keepOutOfBackups(_ name: String)
    /// The document as an error message names it.
    func describe(_ name: String) -> String
}

/// One file per document, written atomically.
private struct FolderDocuments: DocumentBackend {
    let root: URL

    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }

    func read(_ name: String) throws -> Data? {
        let url = url(name)
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        } catch {
            throw ReadFailure(error: .storage(FlickCode.stoFile.tag("Flick cannot read \(url.path) (\(error)). Check the folder's permissions.")), corrupt: false)
        }
    }

    func write(_ data: Data, _ name: String) throws {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: url(name), options: .atomic)
        } catch {
            throw DocumentFailure.write("write", error)
        }
    }

    func moveAside(_ name: String) {
        let url = url(name)
        let stamp = Int(Date().timeIntervalSince1970)
        var aside = url.appendingPathExtension("corrupt-\(stamp)")
        var n = 1
        while FileManager.default.fileExists(atPath: aside.path) {
            aside = url.appendingPathExtension("corrupt-\(stamp)-\(n)")
            n += 1
        }
        try? FileManager.default.moveItem(at: url, to: aside)
    }

    func keepOutOfBackups(_ name: String) {
        var url = url(name)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    func describe(_ name: String) -> String { url(name).path }
}

/// One `UserDefaults` value per document (tvOS). The space is small (about
/// 500 KB on an Apple TV), so a damaged value is kept aside once, not per date.
private struct DefaultsDocuments: DocumentBackend, @unchecked Sendable {
    /// `UserDefaults` is thread-safe.
    let defaults: UserDefaults

    private func key(_ name: String) -> String { "Flick/\(name)" }

    func read(_ name: String) throws -> Data? { defaults.data(forKey: key(name)) }

    func write(_ data: Data, _ name: String) throws { defaults.set(data, forKey: key(name)) }

    func moveAside(_ name: String) {
        defaults.set(defaults.data(forKey: key(name)), forKey: key(name) + ".corrupt")
        defaults.removeObject(forKey: key(name))
    }

    /// Left as is: `UserDefaults` has no backup exclusion, and on tvOS that
    /// is accepted (docs/HANDOFF.md §4).
    func keepOutOfBackups(_ name: String) {}

    func describe(_ name: String) -> String { "its stored \(name)" }
}
