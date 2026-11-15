import Foundation
import Testing
@testable import FlickCore

private func display(_ id: String, primary: Bool) -> DisplayCapabilities {
    DisplayCapabilities(id: id, name: id, isPrimary: primary, width: 1920, height: 1080, hdr: .unsupported)
}

private func report(_ displays: [DisplayCapabilities]) -> CapabilityReport {
    CapabilityReport(
        system: SystemCapabilities(os: .macOS, osVersion: "26", arch: "arm64", cpuThreads: 8),
        displays: displays, audio: AudioCapabilities(), video: VideoCapabilities(), probedAt: Date(timeIntervalSince1970: 0)
    )
}

@Test func hdrStateIsActiveOnlyForActive() {
    #expect(HDRState.active(maxLuminance: 1000, minLuminance: nil, maxFullFrameLuminance: nil).isActive)
    #expect(!HDRState.unsupported.isActive)
    #expect(!HDRState.supportedButOff.isActive)
    #expect(!HDRState.unknown(reason: "x").isActive)
}

@Test func hdrStateJSONUsesTheStateTag() throws {
    for state in [HDRState.unsupported, .supportedButOff, .active(maxLuminance: 1000, minLuminance: 0.01, maxFullFrameLuminance: nil), .unknown(reason: "no API")] {
        #expect(try JSONDecoder().decode(HDRState.self, from: JSONEncoder().encode(state)) == state)
    }
    let json = try #require(String(data: JSONEncoder().encode(HDRState.supportedButOff), encoding: .utf8))
    #expect(json == #"{"state":"supportedButOff"}"#)
}

@Test func passthroughProbeSupportsOnlyProbedFormats() throws {
    let probed = PassthroughProbe.probed(formats: [.ac3, .eac3])
    #expect(probed.supports(.eac3))
    #expect(!probed.supports(.trueHD))
    #expect(!PassthroughProbe.notProbed(reason: "r").supports(.ac3))
    #expect(!PassthroughProbe.notSupportedByPlatform(reason: "r").supports(.ac3))
    #expect(try JSONDecoder().decode(PassthroughProbe.self, from: JSONEncoder().encode(probed)) == probed)
}

@Test func primaryDisplayFallsBackToTheFirst() {
    #expect(report([display("a", primary: false), display("b", primary: true)]).primaryDisplay?.id == "b")
    #expect(report([display("a", primary: false), display("b", primary: false)]).primaryDisplay?.id == "a")
    #expect(report([]).primaryDisplay == nil)
    #expect(report([display("a", primary: false)]).display("a")?.id == "a")
    #expect(report([display("a", primary: false)]).display("z") == nil)
}

@Test func rectContainsIsHalfOpen() {
    let rect = Rect(x: 10, y: 20, width: 100, height: 50)
    #expect(rect.contains(x: 10, y: 20))
    #expect(rect.contains(x: 109, y: 69))
    #expect(!rect.contains(x: 110, y: 30))
    #expect(!rect.contains(x: 50, y: 70))
    #expect(!rect.contains(x: 9, y: 30))
}

@Test func gpuVendorFromPCIID() {
    let table: [(UInt32, GpuVendor)] = [
        (0x10DE, .nvidia), (0x1002, .amd), (0x1022, .amd), (0x8086, .intel), (0x106B, .apple),
        (0x5143, .qualcomm), (0x4D4F_4351, .qualcomm), (0x1414, .microsoft), (0x1234, .other),
    ]
    for (id, vendor) in table { #expect(GpuVendor.fromPCIID(id) == vendor, "\(id)") }
}

@Test func audioLookupsAndHardwareDecoders() {
    let hdmi = AudioDevice(id: "h", name: "TV", connection: .hdmi, channels: 8, passthrough: .notProbed(reason: "r"))
    let audio = AudioCapabilities(devices: [hdmi], defaultDevice: "h")
    #expect(audio.defaultOutput == hdmi)
    #expect(audio.device("x") == nil)
    #expect(AudioCapabilities(devices: [hdmi], defaultDevice: "gone").defaultOutput == nil)

    let video = VideoCapabilities(hardwareDecoders: [HardwareDecoder(codec: .hevc, profile: "Main10", maxBitDepth: 10, api: "videotoolbox")])
    #expect(video.hwDecoder(.hevc, bitDepth: 10) != nil)
    #expect(video.hwDecoder(.hevc, bitDepth: 12) == nil)
    #expect(video.hwDecoder(.h264, bitDepth: 8) == nil)
}

@Test func capabilityReportRoundTripsWithTheAppleAdditions() throws {
    let full = DisplayCapabilities(id: "d", name: "TV", isPrimary: true, width: 3840, height: 2160, hdr: .active(maxLuminance: nil, minLuminance: nil, maxFullFrameLuminance: nil), dolbyVision: true, switchesToHDR: true, bounds: Rect(width: 3840, height: 2160))
    let dev = AudioDevice(id: "a", mpvName: "coreaudio/a", name: "AirPods", connection: .airPlay, channels: 2, passthrough: .probed(formats: [.ac3]), nativeMultichannel: false)
    var r = report([full])
    r.audio = AudioCapabilities(devices: [dev], defaultDevice: "a")
    #expect(try JSONDecoder().decode(CapabilityReport.self, from: JSONEncoder().encode(r)) == r)
    #expect(OSKind.current != .other)
}
