import SwiftUI
import FlickCore
import FlickPlayback

/// Settings › Audio. Port of `AudioSection` in `Settings.tsx`, adapted:
/// *Device*, *Exclusive mode*, DTS and the re-encode need mpv's `coreaudio`
/// output (macOS); on iOS and tvOS mpv decodes every track and the system
/// player sends Dolby to the receiver on its own. The passthrough group is the
/// Mac's; the Apple TV shows what it does for a receiver, and the iPhone and
/// iPad nothing. *Volume levelling* and the re-encode need FFmpeg filters and
/// an encoder this MPVKit build lacks (R-T1-1): shown, off and disabled.
struct AudioRows: View {
    @Environment(AppModel.self) private var app
    @State private var caps: CapabilityReport?

    enum OutputRow: Hashable { case device, channels, volume, volumeBoost, boost, levelling, exclusive }
    enum PassthroughRow: Hashable { case enable, format(BitstreamFormat), reencode, receiverNote }

    /// The Output group, in the desktop's order.
    static func outputRows(for os: OSKind) -> [OutputRow] {
        os == .macOS
            ? [.device, .channels, .volume, .volumeBoost, .boost, .levelling, .exclusive]
            : [.channels, .volume, .volumeBoost, .boost, .levelling]
    }

    /// The Passthrough group. TrueHD and DTS-HD never bitstream on Apple
    /// (CoreAudio has no HBR path, `AudioProbe+macOS`): not offered. iOS and
    /// tvOS give apps no bitstream path at all: no switch can act there, so
    /// the iPhone shows nothing and the Apple TV a read-only receiver note.
    static func passthroughRows(for os: OSKind) -> [PassthroughRow] {
        switch os {
        case .macOS: [.enable, .format(.ac3), .format(.eac3), .format(.dts), .reencode]
        case .tvOS: [.receiverNote]
        case .iOS, .other: []
        }
    }

    static func passthroughTitle(for os: OSKind) -> String {
        os == .tvOS ? L("Home cinema receiver") : L("Passthrough to an AV receiver")
    }

    /// Night mode and Loudness need `acompressor` and `loudnorm` (R-T1-1).
    static let levellingAvailable = false
    /// The re-encode needs FFmpeg's `ac3` encoder (`MPVAbilities.ac3Encoder`).
    static var reencodeAvailable: Bool { MPVAbilities.current(.macOS).ac3Encoder }

    /// The re-encode cannot be turned on without its encoder.
    static func setReencode(_ on: Bool, in audio: inout AudioSettings) {
        audio.ac3Reencode = on && reencodeAvailable
    }

    /// `formatNames`.
    static func formatName(_ format: BitstreamFormat) -> String {
        switch format {
        case .ac3: L("Dolby Digital (AC3)")
        case .eac3: L("Dolby Digital Plus (E-AC3, incl. Atmos)")
        case .dts: "DTS"
        case .dtsHD: L("DTS-HD MA / DTS:X")
        case .trueHD: L("Dolby TrueHD (incl. Atmos)")
        }
    }

    private var os: OSKind { .current }

    /// The device the settings name, else the system default.
    private var device: AudioDevice? {
        guard let caps else { return nil }
        let id = app.settings.audio.device ?? caps.audio.defaultDevice
        return caps.audio.devices.first { $0.id == id }
    }

    var body: some View {
        @Bindable var app = app
        let a = app.settings.audio
        SettingsGroup(L("Output")) {
            ForEach(Self.outputRows(for: os), id: \.self) { row in
                switch row {
                case .device:
                    SelectRow(L("Device"), selection: $app.settings.audio.device, options: devices)
                case .channels:
                    SelectRow(L("Channels"), hint: channelsHint, selection: $app.settings.audio.channels, options: [
                        Choice(.auto, L("Follow system")), Choice(.stereo, L("Stereo")), Choice(.surround51, "5.1"), Choice(.surround71, "7.1"),
                    ])
                case .volume:
                    SliderRow(L("Volume"), value: $app.settings.audio.volume.double, in: 0...100, step: 1) { "\(Int($0)) %" }
                case .volumeBoost:
                    // The desktop adds that a limiter keeps loud scenes from
                    // clipping: this build has no limiter (R-T1-1, R-T15-1).
                    // mpv only: the system player has no boost (D14).
                    ToggleRow(L("Volume boost"), hint: L("Amplifies quiet mixes past 100 %. Not applied to passthrough or to the system player."),
                              isOn: $app.settings.audio.volumeBoost)
                case .boost:
                    SliderRow(L("Boost"), value: $app.settings.audio.volumeBoostPercent.double, in: 110...300, step: 10) { "\(Int($0)) %" }
                        .disabled(!a.volumeBoost)
                case .levelling:
                    SelectRow(L("Volume levelling"), hint: L("Not available in this build."), selection: .constant(Normalization.off), options: [
                        Choice(.off, L("Off")), Choice(.nightMode, L("Night mode")), Choice(.loudness, L("Loudness (EBU R128)")),
                    ])
                    .disabled(!Self.levellingAvailable)
                case .exclusive:
                    ToggleRow(L("Exclusive mode"), hint: L("Bit-perfect output. Other apps are silent while playing."), isOn: $app.settings.audio.exclusive)
                }
            }
        }
        .task { caps = await app.capabilities.report() }

        let passthroughRows = Self.passthroughRows(for: os)
        if !passthroughRows.isEmpty {
            if os == .macOS {
                SettingsGroup(Self.passthroughTitle(for: os), content: { passthroughContent(passthroughRows) }, note: { Text(passthroughNote) })
            } else {
                SettingsGroup(Self.passthroughTitle(for: os)) { passthroughContent(passthroughRows) }
            }
        }
    }

    @ViewBuilder private func passthroughContent(_ rows: [PassthroughRow]) -> some View {
        @Bindable var app = app
        let a = app.settings.audio
        ForEach(rows, id: \.self) { row in
            switch row {
            case .enable:
                ToggleRow(L("Enable passthrough"), isOn: $app.settings.audio.passthrough)
            case .format(let format):
                ToggleRow(Self.formatName(format),
                          hint: device?.passthrough.supports(format) == true ? L("Accepted by this device") : L("Not accepted by this device"),
                          isOn: formatBinding(format))
                    .disabled(!a.passthrough)
            case .reencode:
                ToggleRow(L("Re-encode surround to Dolby Digital"), hint: L("Not available in this build."), isOn: Binding(
                    get: { Self.reencodeAvailable && app.settings.audio.ac3Reencode },
                    set: { Self.setReencode($0, in: &app.settings.audio) }
                ))
                .disabled(!Self.reencodeAvailable)
            case .receiverNote:
                ReceiverNote(route: device ?? caps?.audio.devices.first)
            }
        }
    }

    private var devices: [Choice<String?>] {
        [Choice(nil, L("System default"))] + (caps?.audio.devices ?? []).map { Choice($0.id, $0.name) }
    }

    private var channelsHint: String? {
        guard let device else { return nil }
        return L("The system mixes to \(device.channels) channels (\(device.channelLayout ?? L("unknown layout"))) on this device.")
    }

    private func formatBinding(_ format: BitstreamFormat) -> Binding<Bool> {
        Binding(
            get: { app.settings.audio.passthroughFormats.contains(format) },
            set: { on in
                var formats = app.settings.audio.passthroughFormats.filter { $0 != format }
                if on { formats.append(format) }
                app.settings.audio.passthroughFormats = formats
            }
        )
    }

    /// The desktop's note: a Mac bitstreams AC3, E-AC3 and DTS core through mpv.
    private var passthroughNote: String {
        L("Sends Dolby and DTS tracks untouched so your receiver decodes them. Atmos is only reproduced this way, in Dolby Digital Plus; Dolby TrueHD and DTS-HD cannot be sent from a Mac. Formats your device refused during the last check are marked; the player never forces them, and falls back to decoding if the receiver rejects a stream.")
    }
}

/// tvOS: what the Apple TV does for an AV receiver, read-only. Apps cannot
/// send Dolby or DTS untouched on Apple TV; every track leaves as multichannel
/// PCM, which is lossless for TrueHD and DTS-HD MA.
struct ReceiverNote: View {
    var route: AudioDevice?

    /// "<route>: up to N channels", or nothing when the route is unknown.
    static func status(for route: AudioDevice?) -> String? {
        guard let route else { return nil }
        return L("\(route.name): up to \(route.channels) channels")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let status = Self.status(for: route) {
                Text(status).foregroundStyle(.white.opacity(0.9))
            }
            Text(L("The Apple TV sends every track to your receiver as multichannel PCM. That is lossless for Dolby TrueHD and DTS-HD MA; Atmos and DTS:X height objects are not reproduced, because apps cannot send Dolby or DTS untouched on Apple TV."))
            Text(L("Dolby Digital Plus Atmos is kept when the system player plays the file (MP4 or server-converted streams, not MKV)."))
            Text(L("Tip: in Apple TV Settings, Video and Audio, set Audio Format to Auto. Forcing Dolby Digital 5.1 re-encodes everything to lossy 5.1."))
        }
        .font(.system(size: 15))
        .foregroundStyle(Theme.mutedForeground)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
