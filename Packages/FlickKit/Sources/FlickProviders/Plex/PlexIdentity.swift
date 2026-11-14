import Foundation

/// How this installation identifies itself to Plex (`X-Plex-*` headers).
/// `clientIdentifier` must be stable per installation: plex.tv keys devices
/// and tokens on it. Port of `PlexIdentity` (`DESK/crates/providers/plex/src/auth.rs`).
public struct PlexIdentity: Hashable, Sendable {
    public var product: String
    public var version: String
    public var clientIdentifier: String
    public var deviceName: String
    public var platform: String

    public init(product: String = "Flick", version: String, clientIdentifier: String, deviceName: String, platform: String) {
        self.product = product
        self.version = version
        self.clientIdentifier = clientIdentifier
        self.deviceName = deviceName
        self.platform = platform
    }

    /// Identifies a request. The token travels in a header, never in the URL.
    func apply(to request: inout URLRequest, token: String?) {
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(product, forHTTPHeaderField: "X-Plex-Product")
        request.setValue(version, forHTTPHeaderField: "X-Plex-Version")
        request.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        request.setValue(deviceName, forHTTPHeaderField: "X-Plex-Device-Name")
        request.setValue("PC", forHTTPHeaderField: "X-Plex-Device")
        request.setValue(platform, forHTTPHeaderField: "X-Plex-Platform")
        // Base client profile for unknown desktop clients; the player extends it
        // per request with X-Plex-Client-Profile-Extra.
        request.setValue("Generic", forHTTPHeaderField: "X-Plex-Client-Profile-Name")
        if let token { request.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
    }

    /// Headers for the player's own requests. The transcoder answers 400 to a
    /// request without `X-Plex-Platform` (it picks the client profile from it).
    public func headers(token: String) -> [String: String] {
        [
            "X-Plex-Token": token,
            "X-Plex-Client-Identifier": clientIdentifier,
            "X-Plex-Product": product,
            "X-Plex-Version": version,
            "X-Plex-Platform": platform,
            "X-Plex-Device-Name": deviceName,
        ]
    }
}
