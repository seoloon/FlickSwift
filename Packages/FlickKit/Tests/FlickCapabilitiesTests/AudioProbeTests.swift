import Foundation
import Testing
import FlickCore
@testable import FlickCapabilities
#if os(macOS)
import CoreAudio
#endif

// The 5 `#[test]` of `DESK/crates/capabilities/src/macos/audio.rs`, same
// assertions, then the AVAudioSession additions (pure helpers fed with
// synthetic routes, so they run on macOS too).

#if os(macOS)
@Test func theDefaultOutputIsOneOfTheListedDevices() {
    var notes: [String] = []
    let caps = AudioProbe.probe(notes: &notes)
    if let defaultDevice = caps.defaultDevice {
        #expect(caps.device(defaultDevice) != nil, "\(defaultDevice) missing from \(caps.devices)")
    }
    for d in caps.devices {
        #expect(d.channels > 0 && d.mpvName?.hasPrefix("coreaudio/") == true, "\(d)")
    }
}
#endif

@Test func noDigitalFormatMeansNoBitstream() {
    #expect(AudioProbe.formatsFromRates([]).isEmpty)
}

@Test func aDigitalFormatGivesAC3AndDTS() {
    #expect(AudioProbe.formatsFromRates([48_000, 96_000]) == [.ac3, .dts])
}

@Test func a192kHzDigitalFormatAddsEAC3ButNeverHBRCodecs() {
    let formats = AudioProbe.formatsFromRates([48_000, 192_000])
    #expect(formats.contains(.eac3))
    #expect(!formats.contains(.trueHD) && !formats.contains(.dtsHD))
}

#if os(macOS)
@Test func transportTypesMapToConnections() {
    #expect(AudioProbe.connection(transportType: kAudioDeviceTransportTypeHDMI) == .hdmi)
    #expect(AudioProbe.connection(transportType: kAudioDeviceTransportTypeBuiltIn) == .builtin)
    #expect(AudioProbe.connection(transportType: 0) == .unknown)
    // Apple addition: the model has an AirPlay connection.
    #expect(AudioProbe.connection(transportType: kAudioDeviceTransportTypeAirPlay) == .airPlay)
}
#endif

@Test func routePortTypesMapToConnections() {
    // Raw values of `AVAudioSession.Port` (read from the SDK through Mac Catalyst).
    #expect(AudioProbe.connection(portType: "HDMIOutput") == .hdmi)
    #expect(AudioProbe.connection(portType: "AirPlay") == .airPlay)
    #expect(AudioProbe.connection(portType: "BluetoothA2DPOutput") == .bluetooth)
    #expect(AudioProbe.connection(portType: "BluetoothLE") == .bluetooth)
    #expect(AudioProbe.connection(portType: "BluetoothHFP") == .bluetooth)
    #expect(AudioProbe.connection(portType: "Speaker") == .builtin)
    #expect(AudioProbe.connection(portType: "Receiver") == .builtin)
    #expect(AudioProbe.connection(portType: "Headphones") == .analog)
    #expect(AudioProbe.connection(portType: "LineOut") == .analog)
    #expect(AudioProbe.connection(portType: "USBAudio") == .usb)
    #expect(AudioProbe.connection(portType: "DisplayPort") == .displayPort)
    #expect(AudioProbe.connection(portType: "Virtual") == .virtual)
    #expect(AudioProbe.connection(portType: "CarAudio") == .unknown)
    #expect(AudioProbe.connection(portType: "") == .unknown)
}

@Test func iOSAudioNeverClaimsBitstreamThroughMPV() {
    let route = [
        AudioProbe.RouteOutput(uid: "hdmi-1", name: "LG TV", portType: "HDMIOutput"),
        AudioProbe.RouteOutput(uid: "airplay-1", name: "Living Room", portType: "AirPlay"),
    ]
    let caps = AudioProbe.capabilities(route: route, maximumOutputChannels: 8, sampleRate: 48_000, supportsMultichannelContent: true)
    #expect(caps.defaultDevice == "hdmi-1")
    #expect(caps.devices.map(\.connection) == [.hdmi, .airPlay])
    for d in caps.devices {
        #expect(d.passthrough == .notSupportedByPlatform(reason: "mpv cannot bitstream on iOS and tvOS"))
        #expect(BitstreamFormat.all.allSatisfy { !d.passthrough.supports($0) })
        #expect(d.mpvName == nil)
        #expect(d.channels == 8)
        #expect(d.sampleRate == 48_000)
        #expect(d.nativeMultichannel == true)
    }
    let stereo = AudioProbe.capabilities(route: [route[0]], maximumOutputChannels: 2, sampleRate: nil, supportsMultichannelContent: false)
    #expect(stereo.devices.first?.nativeMultichannel == false)
    #expect(stereo.devices.first?.sampleRate == nil)
    #expect(AudioProbe.capabilities(route: [], maximumOutputChannels: 0, sampleRate: nil, supportsMultichannelContent: false) == AudioCapabilities())
}
