import FlickCore
import VideoToolbox

/// Hardware decoder enumeration through VideoToolbox. Port of
/// `DESK/crates/capabilities/src/macos/video.rs`.
///
/// mpv's `videotoolbox` hwdec (picked by `hwdec=auto-safe`) decodes exactly
/// what `VTIsHardwareDecodeSupported` reports, so this predicts when mpv falls
/// back to the CPU. The call answers per codec, not per profile: HEVC Main10
/// is reported on Apple silicon Macs and on every iOS / tvOS 26 device, where
/// every generation decodes it, and left out on Intel Macs, where it depends
/// on the GPU generation.
public enum VideoProbe {
    /// `CMVideoCodecType` four-character code.
    static func fourcc(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private struct Known {
        var fourcc: UInt32
        var codec: VideoCodec
        var profile: String
        var bitDepth: Int
    }

    private static let knownCodecs: [Known] = [
        Known(fourcc: fourcc("avc1"), codec: .h264, profile: "H.264 High", bitDepth: 8),
        Known(fourcc: fourcc("hvc1"), codec: .hevc, profile: "HEVC Main", bitDepth: 8),
        Known(fourcc: fourcc("av01"), codec: .av1, profile: "AV1 Main", bitDepth: 10),
        Known(fourcc: fourcc("vp09"), codec: .vp9, profile: "VP9 Profile 0", bitDepth: 8),
    ]

    /// Every HEVC hardware decoder of this platform also does Main10.
    private static var hevcMain10WithHEVC: Bool {
        #if os(macOS)
        #if arch(arm64)
        true
        #else
        false
        #endif
        #else
        true
        #endif
    }

    public static func probe(notes: inout [String]) -> VideoCapabilities {
        var decoders: [HardwareDecoder] = []
        for k in knownCodecs where VTIsHardwareDecodeSupported(k.fourcc) {
            func add(_ profile: String, _ bitDepth: Int) {
                decoders.append(HardwareDecoder(codec: k.codec, profile: profile, maxBitDepth: bitDepth, api: "videotoolbox"))
            }
            add(k.profile, k.bitDepth)
            if k.codec == .hevc && hevcMain10WithHEVC {
                add("HEVC Main10", 10)
            }
        }
        #if os(macOS)
        notes.append("Hardware decoders probed through VideoToolbox (per codec; HEVC Main10 assumed on Apple silicon).")
        #else
        notes.append("Hardware decoders probed through VideoToolbox (per codec; HEVC Main10 assumed on every iOS / tvOS 26 device).")
        #endif
        decoders.sort { $0.profile < $1.profile }
        return VideoCapabilities(hardwareDecoders: decoders, hardwareProbeOK: true)
    }
}
