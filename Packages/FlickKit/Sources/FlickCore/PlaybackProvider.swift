import Foundation

/// Playback operations of a media server backend, on top of `MediaProvider`.
/// Same cancellation contract as `MediaProvider`.
public protocol PlaybackProvider: MediaProvider {
    func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo
    func stream(_ request: StreamRequest) async throws -> StreamTarget
    func report(_ report: PlaybackReport) async throws
    func markers(_ id: ItemRef) async throws -> [Marker]
    /// Cinema intros to play before the item. Default: none.
    func prerolls(_ id: ItemRef) async throws -> [ItemRef]
    /// A downloadable file for an external subtitle, when the server has one. Default: `nil`.
    func subtitleFile(_ item: ItemRef, sourceID: String, index: Int) async -> URL?
}

extension PlaybackProvider {
    public func prerolls(_ id: ItemRef) async throws -> [ItemRef] { [] }
    public func subtitleFile(_ item: ItemRef, sourceID: String, index: Int) async -> URL? { nil }
}
