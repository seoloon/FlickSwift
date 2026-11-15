import CoreMedia
import FlickCore
#if os(tvOS)
import AVFoundation
import AVKit
import UIKit
#endif

/// *Match frame rate and dynamic range* (`video.matchDisplay`, tvOS, D12):
/// the display mode the TV should switch to, built from the decided stream.
/// Window-level, so the session (Task 12) applies it for **both** engines.
///
/// Split in two (P3): `spec` is pure and builds on every platform (the
/// refresh rate and a `CMVideoFormatDescription` carrying the codec, size and
/// colour signalling), tested on the macOS host. The tvOS-only part wraps it
/// in an `AVDisplayCriteria` and sets or clears
/// `window.avDisplayManager.preferredDisplayCriteria`.
public enum NativeDisplayCriteria {
    /// What an `AVDisplayCriteria` is made of.
    public struct Spec {
        /// Frames per second; 0 when neither the measure nor the server knows
        /// it (the mode then follows the dynamic range only).
        public let refreshRate: Float
        public let formatDescription: CMVideoFormatDescription
    }

    /// `nil` when `matchDisplay` is off. `frameRate` (measured by the engine)
    /// wins over the server's `video.frameRate`.
    public static func spec(video: VideoStream, frameRate: Double?, matchDisplay: Bool) -> Spec? {
        guard matchDisplay else { return nil }
        let (primaries, transfer, matrix) = colour(video.range)
        var extensions: [CFString: Any] = [
            kCMFormatDescriptionExtension_ColorPrimaries: primaries,
            kCMFormatDescriptionExtension_TransferFunction: transfer,
            kCMFormatDescriptionExtension_YCbCrMatrix: matrix,
        ]
        if let bits = video.bitDepth { extensions[kCMFormatDescriptionExtension_BitsPerComponent] = bits }
        var format: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: codecType(video),
            width: Int32(clamping: video.width),
            height: Int32(clamping: video.height),
            extensions: extensions as CFDictionary,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else { return nil }
        let rate = (frameRate ?? video.frameRate).flatMap { $0.isFinite && $0 > 0 ? Float($0) : nil } ?? 0
        return Spec(refreshRate: rate, formatDescription: format)
    }

    /// Dolby Vision gets its own codec type, which is what switches the TV to
    /// its Dolby Vision mode.
    static func codecType(_ video: VideoStream) -> CMVideoCodecType {
        let dolbyVision = if case .dolbyVision = video.range { true } else { false }
        switch video.codec {
        case .hevc: return dolbyVision ? kCMVideoCodecType_DolbyVisionHEVC : kCMVideoCodecType_HEVC
        case .h264: return kCMVideoCodecType_H264
        case .av1: return kCMVideoCodecType_AV1
        case .vp9: return kCMVideoCodecType_VP9
        case .mpeg2: return kCMVideoCodecType_MPEG2Video
        case .mpeg4: return kCMVideoCodecType_MPEG4Video
        case .vp8, .vc1, .other: return dolbyVision ? kCMVideoCodecType_DolbyVisionHEVC : kCMVideoCodecType_HEVC
        }
    }

    /// Primaries, transfer function and matrix for the stream's range.
    static func colour(_ range: DynamicRange) -> (CFString, CFString, CFString) {
        let bt2020 = (kCMFormatDescriptionColorPrimaries_ITU_R_2020, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ, kCMFormatDescriptionYCbCrMatrix_ITU_R_2020)
        let hlg = (kCMFormatDescriptionColorPrimaries_ITU_R_2020, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG, kCMFormatDescriptionYCbCrMatrix_ITU_R_2020)
        let sdr = (kCMFormatDescriptionColorPrimaries_ITU_R_709_2, kCMFormatDescriptionTransferFunction_ITU_R_709_2, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
        switch range {
        case .hdr10, .hdr10Plus: return bt2020
        case .hlg: return hlg
        case .dolbyVision(_, let compat, _):
            switch compat {
            case .hlg: return hlg
            case .sdr: return sdr
            default: return bt2020
            }
        case .sdr, .unknown: return sdr
        }
    }

    #if os(tvOS)
    /// The criteria for the stream; `nil` when `matchDisplay` is off.
    public static func make(video: VideoStream, frameRate: Double?, matchDisplay: Bool) -> AVDisplayCriteria? {
        spec(video: video, frameRate: frameRate, matchDisplay: matchDisplay).map {
            AVDisplayCriteria(refreshRate: $0.refreshRate, formatDescription: $0.formatDescription)
        }
    }

    /// Sets the window's preferred criteria at load; `nil` clears them at stop.
    @MainActor public static func apply(_ criteria: AVDisplayCriteria?, to window: UIWindow?) {
        guard let manager = window?.avDisplayManager else { return }
        manager.preferredDisplayCriteria = criteria
    }
    #endif
}
