import FlickCore
#if os(iOS) || os(tvOS)
import AVFAudio
#endif

// iOS / tvOS audio route probing (new: the desktop has no counterpart).
//
// The system owns the route: one `AudioDevice` per output port of
// `AVAudioSession.currentRoute`. mpv's AudioUnit output cannot bitstream, so
// passthrough is never claimed; the system player's own multichannel path
// (Dolby Atmos over HDMI or AirPlay) shows up as `nativeMultichannel`.

extension AudioProbe {
    /// One output port of the current route, as plain values (testable off iOS).
    struct RouteOutput: Hashable, Sendable {
        var uid: String
        var name: String
        /// `AVAudioSession.Port` raw value.
        var portType: String
    }

    static let iOSPassthroughReason = "mpv cannot bitstream on iOS and tvOS"

    /// Maps an `AVAudioSession.Port` raw value (read from the SDK through Mac
    /// Catalyst; `HDMI` is `HDMIOutput`) to a connection.
    static func connection(portType: String) -> AudioConnection {
        switch portType {
        case "HDMIOutput": .hdmi
        case "AirPlay": .airPlay
        case "BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP": .bluetooth
        case "Speaker", "Receiver": .builtin
        case "Headphones", "LineOut": .analog
        case "USBAudio": .usb
        case "DisplayPort": .displayPort
        case "Virtual": .virtual
        default: .unknown
        }
    }

    /// The capabilities of a route. The session-wide channel count, sample
    /// rate and multichannel support apply to every port of the route; the
    /// first port is the default output.
    static func capabilities(route: [RouteOutput], maximumOutputChannels: Int, sampleRate: Double?, supportsMultichannelContent: Bool) -> AudioCapabilities {
        let devices = route.map { port in
            AudioDevice(
                id: port.uid,
                mpvName: nil,
                name: port.name,
                connection: connection(portType: port.portType),
                channels: maximumOutputChannels,
                sampleRate: sampleRate.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
                passthrough: .notSupportedByPlatform(reason: iOSPassthroughReason),
                nativeMultichannel: supportsMultichannelContent
            )
        }
        return AudioCapabilities(devices: devices, defaultDevice: devices.first?.id)
    }
}

#if os(iOS) || os(tvOS)
extension AudioProbe {
    public static func probe(notes: inout [String]) -> AudioCapabilities {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs.map {
            RouteOutput(uid: $0.uid, name: $0.portName, portType: $0.portType.rawValue)
        }
        if route.isEmpty {
            notes.append("AVAudioSession reports no output route; audio outputs reported as unknown.")
        } else {
            notes.append("Audio route probed through AVAudioSession (mpv cannot bitstream on iOS and tvOS; the system player handles multichannel).")
        }
        return capabilities(
            route: route,
            maximumOutputChannels: session.maximumOutputNumberOfChannels,
            sampleRate: session.sampleRate,
            supportsMultichannelContent: session.supportsMultichannelContent
        )
    }
}
#endif
