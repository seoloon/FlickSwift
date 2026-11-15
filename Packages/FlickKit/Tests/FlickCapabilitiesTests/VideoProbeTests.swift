import Foundation
import Testing
import FlickCore
@testable import FlickCapabilities

// The 2 `#[test]` of `DESK/crates/capabilities/src/macos/video.rs`.

@Test func fourccIsBigEndianASCII() {
    #expect(VideoProbe.fourcc("avc1") == 0x6176_6331)
}

#if os(macOS)
@Test func everyMacDecodesH264InHardware() {
    var notes: [String] = []
    let caps = VideoProbe.probe(notes: &notes)
    #expect(caps.hwDecoder(.h264, bitDepth: 8) != nil, "\(caps.hardwareDecoders)")
}
#endif
