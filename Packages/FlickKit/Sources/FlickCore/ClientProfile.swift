import Foundation

/// What this device's player can decode, sent to a server so it only
/// transcodes when it has to. Port of `ClientProfile` (`DESK/crates/core/src/playback.rs`);
/// the playback negotiation that uses it arrives with chantier 2.
public struct ClientProfile: Hashable, Codable, Sendable {
    public var name: String
    public var maxBitrate: Int?
    public var videoCodecs: [VideoCodec]
    public var audioCodecs: [AudioCodec]
    public var containers: [String]
    public var subtitleFormats: [SubtitleFormat]
    public var maxWidth: Int
    public var maxHeight: Int
    public var maxAudioChannels: Int

    public init(name: String, maxBitrate: Int? = nil, videoCodecs: [VideoCodec], audioCodecs: [AudioCodec], containers: [String], subtitleFormats: [SubtitleFormat], maxWidth: Int, maxHeight: Int, maxAudioChannels: Int) {
        self.name = name
        self.maxBitrate = maxBitrate
        self.videoCodecs = videoCodecs
        self.audioCodecs = audioCodecs
        self.containers = containers
        self.subtitleFormats = subtitleFormats
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.maxAudioChannels = maxAudioChannels
    }
}
