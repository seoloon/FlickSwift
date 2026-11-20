import SwiftUI
import FlickCore
import FlickPlayback

/// Settings › Audio. Port of `AudioSection` in `Settings.tsx`, adapted:
/// *Device*, *Exclusive mode*, DTS and the re-encode need mpv's `coreaudio`
/// output (macOS); on iOS and tvOS mpv decodes every track and the system
/// player sends Dolby to the receiver on its own. *Volume levelling* and the
/// re-encode need FFmpeg filters and an encoder this MPVKit build lacks
/// (R-T1-1): shown, off and disabled.
struct AudioRows: View {
    @Environment(AppModel.self) private var app
    @State private var caps: CapabilityReport?

    enum OutputRow: Hashable { case device, channels, volume, volumeBoost, boost, levelling, exclusive }
    enum PassthroughRow: Hashable { case enable, format(BitstreamFormat), reencode }

    /// The Output group, in the desktop's order.
    static func outputRows(for os: OSKind) -> [OutputRow] {
        os == .macOS
            ? [.device, .channels, .volume, .volumeBoost, .boost, .levelling, .exclusive]
            : [.channels, .volume, .volumeBoost, .boost, .levelling]
    }

    /// The Passthrough group. TrueHD and DTS-HD never bitstream on Apple
    /// (CoreAudio has no HBR path, `AudioProbe+macOS`): not offered.
    static func passthroughRows(for os: OSKind) -> [PassthroughRow] {
        os == .macOS
            ? [.enable, .format(.ac3), .format(.eac3), .format(.dts), .reencode]
            : [.enable, .format(.ac3), .format(.eac3)]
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
        SettingsGroup(L("Passthrough to an AV receiver"), content: {
            ForEach(Self.passthroughRows(for: os), id: \.self) { row in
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
                }
            }
        }, note: {
            Text(passthroughNote)
        })
        .task { caps = await app.capabilities.report() }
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

    /// The desktop's note, said for what this platform can do: a Mac
    /// bitstreams AC3, E-AC3 and DTS core through mpv; iOS and tvOS leave
    /// Dolby to the system player.
    private var passthroughNote: String {
        if os == .macOS {
            L("Sends Dolby and DTS tracks untouched so your receiver decodes them. Atmos is only reproduced this way, in Dolby Digital Plus; Dolby TrueHD and DTS-HD cannot be sent from a Mac. Formats your device refused during the last check are marked; the player never forces them, and falls back to decoding if the receiver rejects a stream.")
        } else {
            L("These switches apply to mpv, which decodes every track on this device: it cannot send Dolby or DTS untouched here. The system player sends Dolby Digital and Dolby Digital Plus (Atmos included) to your receiver on its own.")
        }
    }
}
