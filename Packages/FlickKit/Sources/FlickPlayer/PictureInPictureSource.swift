import AVKit

/// What an engine offers for Picture in Picture: the content source the PiP
/// controller (Task 17) is built on. An engine that cannot do PiP returns
/// `nil` from `PlayerEngine.pictureInPicture`.
@MainActor
public struct PictureInPictureSource: Sendable {
    public let contentSource: AVPictureInPictureController.ContentSource

    public init(_ contentSource: AVPictureInPictureController.ContentSource) {
        self.contentSource = contentSource
    }
}
