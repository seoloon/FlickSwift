import FlickCore
#if os(macOS)
import CoreAudio
#endif

// CoreAudio output device probing. Port of
// `DESK/crates/capabilities/src/macos/audio.rs`, line for line.
//
// Lists the devices that have output streams, with the connection type, the
// channel count of the output stream format and the nominal sample rate.
// Passthrough follows what mpv's exclusive CoreAudio output does: it needs a
// stream whose *physical* formats include a compressed one (`ac-3` or the
// IEC 60958 `cac3`), which macOS only lists when the sink (AVR, TV over HDMI,
// optical DAC) reported it. That gives AC3 and DTS core; E-AC3 additionally
// needs a 192 kHz (4x) format. CoreAudio has no HBR path, so TrueHD, DTS-HD and
// Atmos never bitstream. Acceptance is necessary, not sufficient: the player
// still detects a refusal at runtime.

extension AudioProbe {
    /// Formats mpv can bitstream, from the sample rates of a device's compressed physical formats.
    static func formatsFromRates(_ rates: [Double]) -> [BitstreamFormat] {
        if rates.isEmpty { return [] }
        var formats: [BitstreamFormat] = [.ac3, .dts]
        // E-AC3 rides IEC 61937 at 4x the base rate.
        if rates.contains(where: { $0 >= 192_000 }) {
            formats.append(.eac3)
        }
        return formats
    }
}

#if os(macOS)
extension AudioProbe {
    private typealias ID = AudioObjectID

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// A fixed-size property (`UInt32`, `Float64`, an object id…), `nil` when the object lacks it.
    private static func get<T>(_ object: ID, _ address: AudioObjectPropertyAddress, as _: T.Type, zero: T) -> T? {
        var addr = address
        var value = zero
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    /// A variable-size property as raw bytes, 8-aligned so it can hold an `AudioBufferList`.
    private static func getBytes(_ object: ID, _ address: AudioObjectPropertyAddress) -> [UInt64]? {
        var addr = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
        var buf = [UInt64](repeating: 0, count: (Int(size) + 7) / 8)
        let status = buf.withUnsafeMutableBytes { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0.baseAddress!) }
        return status == noErr ? buf : nil
    }

    private static func getString(_ object: ID, _ address: AudioObjectPropertyAddress) -> String? {
        var addr = address
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0) }
        // CoreAudio hands over a +1 retained CFString for these properties.
        guard status == noErr, let string = value?.takeRetainedValue() else { return nil }
        return string as String
    }

    private static func propertySize(_ object: ID, _ address: AudioObjectPropertyAddress) -> UInt32? {
        var addr = address
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr ? size : nil
    }

    private static func outputChannels(_ device: ID) -> Int {
        guard let buf = getBytes(device, address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)) else {
            return 0
        }
        // The property is an `AudioBufferList` whose `mNumberBuffers` entries
        // follow each other from `mBuffers`, all inside `buf`.
        return buf.withUnsafeBytes { raw in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: raw.baseAddress!.assumingMemoryBound(to: AudioBufferList.self)))
            return list.reduce(0) { $0 + Int($1.mNumberChannels) }
        }
    }

    /// Highest sample rate of each compressed (digital) physical format a stream offers.
    private static func digitalRates(_ stream: ID) -> [Double] {
        let addr = address(kAudioStreamPropertyAvailablePhysicalFormats, kAudioObjectPropertyScopeGlobal)
        guard let buf = getBytes(stream, addr) else { return [] }
        let count = Int(propertySize(stream, addr) ?? 0) / MemoryLayout<AudioStreamRangedDescription>.size
        // The property is an array of `count` `AudioStreamRangedDescription`
        // inside `buf` (a `UInt64` buffer, so aligned for the 8-byte fields).
        return buf.withUnsafeBytes { raw in
            raw.bindMemory(to: AudioStreamRangedDescription.self).prefix(count)
                .filter { $0.mFormat.mFormatID == kAudioFormatAC3 || $0.mFormat.mFormatID == kAudioFormat60958AC3 }
                .map { max($0.mSampleRateRange.mMaximum, $0.mFormat.mSampleRate) }
        }
    }

    private static func passthrough(_ device: ID) -> PassthroughProbe {
        let addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        let streams = getBytes(device, addr)
        let count = Int(propertySize(device, addr) ?? 0) / MemoryLayout<ID>.size
        guard let streams else {
            return .notProbed(reason: "the device lists no output stream")
        }
        // The property is an array of `count` stream ids inside `streams`.
        let ids = streams.withUnsafeBytes { Array($0.bindMemory(to: ID.self).prefix(count)) }
        let rates = ids.flatMap(digitalRates)
        return .probed(formats: formatsFromRates(rates))
    }

    static func connection(transportType: UInt32) -> AudioConnection {
        switch transportType {
        case kAudioDeviceTransportTypeHDMI: .hdmi
        case kAudioDeviceTransportTypeDisplayPort: .displayPort
        case kAudioDeviceTransportTypeUSB: .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeBuiltIn: .builtin
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: .virtual
        // Apple addition: the model has an AirPlay connection.
        case kAudioDeviceTransportTypeAirPlay: .airPlay
        default: .unknown
        }
    }

    private static func describe(_ device: ID) -> AudioDevice? {
        let channels = outputChannels(device)
        if channels == 0 { return nil }
        guard let uid = getString(device, address(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal)) else { return nil }
        let name = getString(device, address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)) ?? uid
        let transport = get(device, address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), as: UInt32.self, zero: 0) ?? 0
        let rate = get(device, address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal), as: Float64.self, zero: 0)
        return AudioDevice(
            id: uid,
            mpvName: "coreaudio/\(uid)",
            name: name,
            connection: connection(transportType: transport),
            channels: min(channels, Int(UInt8.max)),
            channelLayout: nil,
            sampleRate: rate.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
            passthrough: passthrough(device)
        )
    }

    public static func probe(notes: inout [String]) -> AudioCapabilities {
        let devicesAddress = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        guard let buf = getBytes(system, devicesAddress) else {
            notes.append("CoreAudio device enumeration failed; audio outputs reported as unknown.")
            return AudioCapabilities()
        }
        let count = Int(propertySize(system, devicesAddress) ?? 0) / MemoryLayout<ID>.size
        // The property is an array of `count` `AudioObjectID` inside `buf`.
        let ids = buf.withUnsafeBytes { Array($0.bindMemory(to: ID.self).prefix(count)) }
        let devices = ids.compactMap(describe)
        let defaultID = get(system, address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal), as: ID.self, zero: 0)
        let defaultDevice = defaultID.flatMap { getString($0, address(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal)) }
        notes.append("Audio outputs and their compressed formats probed through CoreAudio (no HBR: TrueHD and DTS-HD never bitstream).")
        return AudioCapabilities(devices: devices, defaultDevice: defaultDevice)
    }
}
#endif
