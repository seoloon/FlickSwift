import Foundation

/// How this installation identifies itself to Jellyfin. `deviceId` must be
/// stable per installation: Jellyfin keys sessions and tokens on it.
/// Port of `ClientIdentity` (`DESK/crates/providers/jellyfin/src/auth.rs`).
public struct JellyfinIdentity: Hashable, Sendable {
    public var client: String
    public var device: String
    public var deviceId: String
    public var version: String

    public init(client: String = "Flick", device: String, deviceId: String, version: String) {
        self.client = client
        self.device = device
        self.deviceId = deviceId
        self.version = version
    }

    /// `Authorization: MediaBrowser …` header value (Jellyfin 10.8 and later).
    public func header(token: String?) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "") }
        var h = "MediaBrowser Client=\"\(esc(client))\", Device=\"\(esc(device))\", DeviceId=\"\(esc(deviceId))\", Version=\"\(esc(version))\""
        if let token { h += ", Token=\"\(esc(token))\"" }
        return h
    }
}
