import Foundation

// Capability model: what *this* machine can verifiably do. Port of
// `DESK/crates/core/src/capabilities.rs`. Every field distinguishes "known
// false" from "unknown"; the decision engine treats unknown as "not
// guaranteed" and never promises a capability (HDR output, bitstreaming…)
// that was not positively detected.

public struct CapabilityReport: Hashable, Codable, Sendable {
    public var system: SystemCapabilities
    public var displays: [DisplayCapabilities]
    public var audio: AudioCapabilities
    public var video: VideoCapabilities
    public var probedAt: Date
    /// Human-readable caveats discovered while probing.
    public var notes: [String]

    public init(system: SystemCapabilities, displays: [DisplayCapabilities], audio: AudioCapabilities, video: VideoCapabilities, probedAt: Date, notes: [String] = []) {
        self.system = system
        self.displays = displays
        self.audio = audio
        self.video = video
        self.probedAt = probedAt
        self.notes = notes
    }

    public var primaryDisplay: DisplayCapabilities? {
        displays.first { $0.isPrimary } ?? displays.first
    }

    public func display(_ id: String) -> DisplayCapabilities? {
        displays.first { $0.id == id }
    }
}

public struct SystemCapabilities: Hashable, Codable, Sendable {
    public var os: OSKind
    public var osVersion: String
    public var arch: String
    public var cpuModel: String?
    public var cpuThreads: Int
    public var memoryBytes: Int?
    public var gpus: [GpuInfo]

    public init(os: OSKind, osVersion: String, arch: String, cpuModel: String? = nil, cpuThreads: Int, memoryBytes: Int? = nil, gpus: [GpuInfo] = []) {
        self.os = os
        self.osVersion = osVersion
        self.arch = arch
        self.cpuModel = cpuModel
        self.cpuThreads = cpuThreads
        self.memoryBytes = memoryBytes
        self.gpus = gpus
    }
}

public enum OSKind: String, Hashable, Codable, Sendable {
    case macOS, iOS, tvOS, other

    public static var current: OSKind {
        #if os(macOS)
        .macOS
        #elseif os(tvOS)
        .tvOS
        #elseif os(iOS)
        .iOS
        #else
        .other
        #endif
    }
}

public struct GpuInfo: Hashable, Codable, Sendable {
    public var name: String
    public var vendor: GpuVendor
    public var dedicatedMemoryBytes: Int?
    public var driverVersion: String?

    public init(name: String, vendor: GpuVendor, dedicatedMemoryBytes: Int? = nil, driverVersion: String? = nil) {
        self.name = name
        self.vendor = vendor
        self.dedicatedMemoryBytes = dedicatedMemoryBytes
        self.driverVersion = driverVersion
    }
}

public enum GpuVendor: String, Hashable, Codable, Sendable {
    case nvidia, amd, intel, apple, qualcomm, microsoft, other

    public static func fromPCIID(_ id: UInt32) -> GpuVendor {
        switch id {
        case 0x10DE: .nvidia
        case 0x1002, 0x1022: .amd
        case 0x8086: .intel
        case 0x106B: .apple
        case 0x5143, 0x4D4F_4351: .qualcomm
        case 0x1414: .microsoft
        default: .other
        }
    }
}

/// HDR state of one display *as the OS currently drives it*. Tagged by `state`.
public enum HDRState: Hashable, Codable, Sendable {
    /// The OS reports the panel cannot do HDR.
    case unsupported
    /// HDR capable, but the OS HDR mode is off. Playing HDR here means
    /// tone-mapping to SDR; we can suggest enabling it.
    case supportedButOff
    /// The OS composes in HDR (macOS EDR, tvOS HDR mode).
    case active(maxLuminance: Double?, minLuminance: Double?, maxFullFrameLuminance: Double?)
    case unknown(reason: String)

    public var isActive: Bool {
        if case .active = self { true } else { false }
    }

    private enum CodingKeys: String, CodingKey { case state, maxLuminance, minLuminance, maxFullFrameLuminance, reason }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "unsupported": self = .unsupported
        case "supportedButOff": self = .supportedButOff
        case "active":
            self = .active(
                maxLuminance: try c.decodeIfPresent(Double.self, forKey: .maxLuminance),
                minLuminance: try c.decodeIfPresent(Double.self, forKey: .minLuminance),
                maxFullFrameLuminance: try c.decodeIfPresent(Double.self, forKey: .maxFullFrameLuminance)
            )
        case "unknown": self = .unknown(reason: try c.decode(String.self, forKey: .reason))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "unknown HDR state `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .unsupported: try c.encode("unsupported", forKey: .state)
        case .supportedButOff: try c.encode("supportedButOff", forKey: .state)
        case let .active(maxLuminance, minLuminance, maxFullFrameLuminance):
            try c.encode("active", forKey: .state)
            try c.encode(maxLuminance, forKey: .maxLuminance)
            try c.encode(minLuminance, forKey: .minLuminance)
            try c.encode(maxFullFrameLuminance, forKey: .maxFullFrameLuminance)
        case .unknown(let reason):
            try c.encode("unknown", forKey: .state)
            try c.encode(reason, forKey: .reason)
        }
    }
}

public struct DisplayCapabilities: Hashable, Codable, Sendable {
    /// OS identifier (CGDirectDisplayID, screen name…).
    public var id: String
    public var name: String
    public var isPrimary: Bool
    public var width: Int
    public var height: Int
    public var refreshHz: Double?
    public var bitsPerColor: Int?
    public var hdr: HDRState
    /// Whether the display shows Dolby Vision (`nil`: unknown). Apple addition.
    public var dolbyVision: Bool?
    /// The TV switches itself to HDR for HDR content (tvOS, `AVDisplayCriteria`). Apple addition.
    public var switchesToHDR: Bool
    /// Rectangle in virtual-screen coordinates (to map a window to a display).
    public var bounds: Rect

    public init(id: String, name: String, isPrimary: Bool, width: Int, height: Int, refreshHz: Double? = nil, bitsPerColor: Int? = nil, hdr: HDRState, dolbyVision: Bool? = nil, switchesToHDR: Bool = false, bounds: Rect = Rect()) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.width = width
        self.height = height
        self.refreshHz = refreshHz
        self.bitsPerColor = bitsPerColor
        self.hdr = hdr
        self.dolbyVision = dolbyVision
        self.switchesToHDR = switchesToHDR
        self.bounds = bounds
    }
}

public struct Rect: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int = 0, y: Int = 0, width: Int = 0, height: Int = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Half-open: the left/top edges are inside, the right/bottom edges are not.
    public func contains(x px: Int, y py: Int) -> Bool {
        px >= x && py >= y && px < x + width && py < y + height
    }
}

public struct AudioCapabilities: Hashable, Codable, Sendable {
    public var devices: [AudioDevice]
    /// Id of the OS default render device.
    public var defaultDevice: String?

    public init(devices: [AudioDevice] = [], defaultDevice: String? = nil) {
        self.devices = devices
        self.defaultDevice = defaultDevice
    }

    public func device(_ id: String) -> AudioDevice? {
        devices.first { $0.id == id }
    }

    public var defaultOutput: AudioDevice? {
        defaultDevice.flatMap(device)
    }
}

public enum AudioConnection: String, Hashable, Codable, Sendable {
    case hdmi, displayPort, spdif, usb, bluetooth, analog, builtin, virtual, unknown
    /// AirPlay route (Apple addition).
    case airPlay
}

/// Result of probing a device for compressed passthrough. Tagged by `state`.
public enum PassthroughProbe: Hashable, Codable, Sendable {
    /// Formats the OS audio stack accepted. Acceptance is necessary but not
    /// sufficient: the sink (AVR/TV) may still reject it, which the player
    /// detects at runtime.
    case probed(formats: [BitstreamFormat])
    /// The platform cannot bitstream at all (e.g. no API for it).
    case notSupportedByPlatform(reason: String)
    case notProbed(reason: String)

    public func supports(_ format: BitstreamFormat) -> Bool {
        if case .probed(let formats) = self { formats.contains(format) } else { false }
    }

    private enum CodingKeys: String, CodingKey { case state, formats, reason }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "probed": self = .probed(formats: try c.decode([BitstreamFormat].self, forKey: .formats))
        case "notSupportedByPlatform": self = .notSupportedByPlatform(reason: try c.decode(String.self, forKey: .reason))
        case "notProbed": self = .notProbed(reason: try c.decode(String.self, forKey: .reason))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "unknown passthrough probe `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .probed(let formats):
            try c.encode("probed", forKey: .state)
            try c.encode(formats, forKey: .formats)
        case .notSupportedByPlatform(let reason):
            try c.encode("notSupportedByPlatform", forKey: .state)
            try c.encode(reason, forKey: .reason)
        case .notProbed(let reason):
            try c.encode("notProbed", forKey: .state)
            try c.encode(reason, forKey: .reason)
        }
    }
}

public struct AudioDevice: Hashable, Codable, Sendable {
    /// OS endpoint id.
    public var id: String
    /// Name libmpv uses for `--audio-device` (e.g. `coreaudio/<uid>`).
    public var mpvName: String?
    public var name: String
    public var connection: AudioConnection
    /// Channels of the OS mixer format (what shared-mode PCM output gets).
    public var channels: Int
    public var channelLayout: String?
    public var sampleRate: Int?
    public var passthrough: PassthroughProbe
    /// The route accepts multichannel PCM (AVAudioSession; `nil`: unknown). Apple addition.
    public var nativeMultichannel: Bool?

    public init(id: String, mpvName: String? = nil, name: String, connection: AudioConnection, channels: Int, channelLayout: String? = nil, sampleRate: Int? = nil, passthrough: PassthroughProbe, nativeMultichannel: Bool? = nil) {
        self.id = id
        self.mpvName = mpvName
        self.name = name
        self.connection = connection
        self.channels = channels
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
        self.passthrough = passthrough
        self.nativeMultichannel = nativeMultichannel
    }
}

public struct VideoCapabilities: Hashable, Codable, Sendable {
    /// Hardware decode profiles exposed by the GPU driver.
    public var hardwareDecoders: [HardwareDecoder]
    /// Whether hardware decode enumeration actually ran (vs. unknown).
    public var hardwareProbeOK: Bool
    /// Decoders available in the playback engine (software, FFmpeg).
    public var softwareCodecs: [VideoCodec]

    public init(hardwareDecoders: [HardwareDecoder] = [], hardwareProbeOK: Bool = false, softwareCodecs: [VideoCodec] = []) {
        self.hardwareDecoders = hardwareDecoders
        self.hardwareProbeOK = hardwareProbeOK
        self.softwareCodecs = softwareCodecs
    }

    public func hwDecoder(_ codec: VideoCodec, bitDepth: Int) -> HardwareDecoder? {
        hardwareDecoders.first { $0.codec == codec && $0.maxBitDepth >= bitDepth }
    }
}

public struct HardwareDecoder: Hashable, Codable, Sendable {
    public var codec: VideoCodec
    /// Driver profile name, e.g. `HEVC Main10`.
    public var profile: String
    public var maxBitDepth: Int
    /// Decoding API (`videotoolbox`…).
    public var api: String
    public var maxWidth: Int?
    public var maxHeight: Int?

    public init(codec: VideoCodec, profile: String, maxBitDepth: Int, api: String, maxWidth: Int? = nil, maxHeight: Int? = nil) {
        self.codec = codec
        self.profile = profile
        self.maxBitDepth = maxBitDepth
        self.api = api
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
    }
}
