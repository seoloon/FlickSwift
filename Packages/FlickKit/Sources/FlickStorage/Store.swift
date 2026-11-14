import Foundation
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

/// Small documents (`settings.json`, `servers.json`, `identity.json`),
/// written atomically. A file that cannot be read is renamed aside as
/// `<name>.corrupt-<timestamp>` and replaced by the defaults.
public final class Store: Sendable {
    public let paths: Paths

    public init(paths: Paths) throws {
        self.paths = paths
        do {
            try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        } catch {
            throw FlickError.storage(FlickCode.stoFile.tag("Flick cannot create its folder \(paths.root.path) (\(error))."))
        }
    }

    public func loadSettings() -> Settings {
        loadOrDefault(paths.settings, default: Settings())
    }

    public func saveSettings(_ settings: Settings) throws {
        try write(settings, to: paths.settings)
    }

    public func loadServers() -> [ServerDescriptor] {
        loadOrDefault(paths.servers, default: [])
    }

    public func saveServers(_ servers: [ServerDescriptor]) throws {
        try write(servers, to: paths.servers)
    }

    /// The installation identity. It is generated once, only when the file
    /// is missing (or damaged: then kept aside first). An unreadable file
    /// throws instead: regenerating would orphan the server-side sessions.
    public func identity() throws -> Identity {
        do {
            if let found = try read(Identity.self, at: paths.identity) { return found }
        } catch let failure as ReadFailure where failure.corrupt {
            moveAside(paths.identity)
        } catch let failure as ReadFailure {
            throw failure.error
        }
        let fresh = Identity(deviceId: UUID().uuidString.lowercased(), deviceName: Self.deviceName())
        try write(fresh, to: paths.identity)
        return fresh
    }

    // MARK: Files

    private struct ReadFailure: Error {
        var error: FlickError
        var corrupt: Bool
    }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        } catch {
            throw ReadFailure(error: .storage(FlickCode.stoFile.tag("Flick cannot read \(url.path) (\(error)). Check the folder's permissions.")), corrupt: false)
        }
        do {
            return try JSONStore.decoder.decode(T.self, from: data)
        } catch {
            throw ReadFailure(error: .storage(FlickCode.stoFile.tag("Flick cannot read \(url.path) (\(error)). If the file is damaged, delete it to start from the defaults.")), corrupt: true)
        }
    }

    /// Never crash on a damaged file: keep it aside, start from the defaults.
    private func loadOrDefault<T: Decodable>(_ url: URL, default value: T) -> T {
        do {
            return try read(T.self, at: url) ?? value
        } catch {
            moveAside(url)
            return value
        }
    }

    private func moveAside(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        var aside = url.appendingPathExtension("corrupt-\(stamp)")
        var n = 1
        while FileManager.default.fileExists(atPath: aside.path) {
            aside = url.appendingPathExtension("corrupt-\(stamp)-\(n)")
            n += 1
        }
        try? FileManager.default.moveItem(at: url, to: aside)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        func fail(_ what: String, _ error: any Error) -> FlickError {
            .storage(FlickCode.stoFile.tag("Flick could not \(what) its data file (\(error)). Check the disk space and the folder's permissions."))
        }
        let data: Data
        do { data = try JSONStore.encoder.encode(value) } catch { throw fail("encode the data of", error) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw fail("write", error)
        }
    }

    private static func deviceName() -> String {
        let host = ProcessInfo.processInfo.hostName
        return host.isEmpty || host == "localhost" ? "Flick" : host
    }
}
