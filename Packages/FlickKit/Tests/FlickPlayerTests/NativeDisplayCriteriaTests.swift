import CoreMedia
import Testing
import FlickCore
@testable import FlickPlayer

/// D12: the display criteria (tvOS `AVDisplayCriteria`) are built from the
/// decided stream, for both engines. The pure part (refresh rate and
/// `CMVideoFormatDescription`) is tested on every host.
@Suite struct NativeDisplayCriteriaTests {
    private static let hdr10 = VideoStream(index: 0, codec: .hevc, width: 3840, height: 2160, bitDepth: 10, frameRate: 23.976, range: .hdr10)

    private static func ext(_ format: CMFormatDescription, _ key: CFString) -> String? {
        CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
    }

    @Test func displayCriteriaCarryFrameRateAndPQTransfer() throws {
        let spec = try #require(NativeDisplayCriteria.spec(video: Self.hdr10, frameRate: nil, matchDisplay: true))
        #expect(abs(spec.refreshRate - 23.976) < 0.001)
        let format = spec.formatDescription
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC)
        let size = CMVideoFormatDescriptionGetDimensions(format)
        #expect(size.width == 3840 && size.height == 2160)
        #expect(Self.ext(format, kCMFormatDescriptionExtension_TransferFunction) == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
        #expect(Self.ext(format, kCMFormatDescriptionExtension_ColorPrimaries) == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String)
        #expect(Self.ext(format, kCMFormatDescriptionExtension_YCbCrMatrix) == kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String)

        // A measured frame rate wins over the server's.
        let measured = try #require(NativeDisplayCriteria.spec(video: Self.hdr10, frameRate: 25, matchDisplay: true))
        #expect(measured.refreshRate == 25)

        // HLG, Dolby Vision and SDR carry their own signalling.
        var hlg = Self.hdr10
        hlg.range = .hlg
        let hlgFormat = try #require(NativeDisplayCriteria.spec(video: hlg, frameRate: nil, matchDisplay: true)).formatDescription
        #expect(Self.ext(hlgFormat, kCMFormatDescriptionExtension_TransferFunction) == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        var dv = Self.hdr10
        dv.range = .dolbyVision(profile: 8, compat: .hdr10, enhancementLayer: false)
        let dvFormat = try #require(NativeDisplayCriteria.spec(video: dv, frameRate: nil, matchDisplay: true)).formatDescription
        #expect(CMFormatDescriptionGetMediaSubType(dvFormat) == kCMVideoCodecType_DolbyVisionHEVC)
        #expect(Self.ext(dvFormat, kCMFormatDescriptionExtension_TransferFunction) == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
        let sdr = VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, frameRate: 59.94, range: .sdr)
        let sdrFormat = try #require(NativeDisplayCriteria.spec(video: sdr, frameRate: nil, matchDisplay: true)).formatDescription
        #expect(CMFormatDescriptionGetMediaSubType(sdrFormat) == kCMVideoCodecType_H264)
        #expect(Self.ext(sdrFormat, kCMFormatDescriptionExtension_TransferFunction) == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
    }

    @Test func displayCriteriaAreNilWhenMatchDisplayIsOff() {
        #expect(NativeDisplayCriteria.spec(video: Self.hdr10, frameRate: 23.976, matchDisplay: false) == nil)
    }
}
