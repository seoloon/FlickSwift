import SwiftUI
import FlickCore

/// Settings › Video & HDR, word for word from `Settings.tsx` (Decoding,
/// Displays with `hdrText`, HDR), adapted to each platform (D12).
struct VideoRows: View {
    @Environment(AppModel.self) private var app
    @State private var caps: CapabilityReport?
    @State private var checking = false

    enum Row: Hashable { case hardwareDecoding, deinterlacing, displayResolution, frameSync, motionSmoothing, matchDisplay }

    /// The Decoding group. *Display resolution* is the client-side picture
    /// limit and stays everywhere; on tvOS *Frame synchronisation* and
    /// *Motion smoothing* give way to *Match frame rate and dynamic range*,
    /// the TV's own switch (D12).
    static func rows(for os: OSKind) -> [Row] {
        os == .tvOS
            ? [.hardwareDecoding, .deinterlacing, .displayResolution, .matchDisplay]
            : [.hardwareDecoding, .deinterlacing, .displayResolution, .frameSync, .motionSmoothing]
    }

    /// `hdrText`.
    static func hdrText(_ state: HDRState) -> String {
        switch state {
        case .active(let peak, _, _):
            if let peak { return L("HDR on, peak \(Int(peak.rounded())) nits") }
            return L("HDR on")
        case .supportedButOff: return L("HDR capable, but off in the system settings")
        case .unsupported: return L("SDR display")
        case .unknown(let reason): return L("Unknown (\(reason))")
        }
    }

    /// `DISPLAY_TIERS`, the top one reading "4K (no limit)".
    static var displayLimits: [Choice<Int>] {
        Quality.allDisplayTiers.map { Choice($0.height, $0.height == Quality.displayTop ? L("4K (no limit)") : $0.label) }
    }

    var body: some View {
        @Bindable var app = app
        let v = app.settings.video
        SettingsGroup(L("Decoding"), content: {
            ForEach(Self.rows(for: .current), id: \.self) { row in
                switch row {
                case .hardwareDecoding:
                    SelectRow(L("Hardware decoding"), selection: $app.settings.video.hardwareDecoding, options: [
                        Choice(.auto, L("Automatic")), Choice(.off, L("Off (processor only)")),
                    ])
                case .deinterlacing:
                    SelectRow(L("Deinterlacing"), selection: $app.settings.video.deinterlace, options: [
                        Choice(.auto, L("When flagged")), Choice(.on, L("Always")), Choice(.off, L("Never")),
                    ])
                case .displayResolution:
                    SelectRow(L("Display resolution"), hint: L("\(Quality.displayNote) The player's menu only offers sizes the title can reach."),
                              selection: $app.settings.video.maxResolution, options: Self.displayLimits)
                case .frameSync:
                    SelectRow(L("Frame synchronisation"), hint: L("Match to display reduces judder when the refresh rate differs from the film's."),
                              selection: $app.settings.video.frameSync, options: [
                                  Choice(.audio, L("Follow audio clock")), Choice(.displayResample, L("Match to display")),
                              ])
                case .motionSmoothing:
                    ToggleRow(L("Motion smoothing"), hint: L("Requires Match to display. Some viewers dislike the look."), isOn: $app.settings.video.interpolation)
                        .disabled(v.frameSync != .displayResample)
                case .matchDisplay:
                    ToggleRow(L("Match frame rate and dynamic range"),
                              hint: L("The TV switches to each title's frame rate and dynamic range. Needs Match Content in the Apple TV's Video and Audio settings."),
                              isOn: $app.settings.video.matchDisplay)
                }
            }
        }, note: {
            if let caps { Text(decodersNote(caps.video)) }
        })
        if let caps, !caps.displays.isEmpty {
            SettingsGroup(L("Displays")) {
                ForEach(Array(caps.displays.enumerated()), id: \.offset) { _, d in
                    InfoRow(d.name) {
                        HStack(spacing: 8) {
                            Text(verbatim: "\(d.width)×\(d.height)" + (d.refreshHz.map { " · \(Int($0.rounded())) Hz" } ?? ""))
                            Pill(Self.hdrText(d.hdr), tone: d.hdr == .supportedButOff ? .warn : .plain)
                        }
                    }
                }
            }
        }
        SettingsGroup(L("HDR"), content: {
            SelectRow(L("HDR output"), selection: $app.settings.video.hdr, options: [
                Choice(.auto, L("When the display is in HDR")), Choice(.forceSDR, L("Always convert to SDR")),
            ])
            SelectRow(L("Tone mapping"), hint: L("How HDR is converted for SDR screens."), selection: $app.settings.video.toneMapping, options: [
                Choice(.auto, L("Automatic")), Choice(.bt2390, "BT.2390"), Choice(.spline, L("Spline")),
                Choice(.hable, L("Hable")), Choice(.mobius, L("Möbius")), Choice(.clip, L("Clip")),
            ])
            ToggleRow(L("Scene-by-scene brightness analysis"), hint: L("Better tone mapping at a small GPU cost."), isOn: $app.settings.video.hdrPeakDetection)
            LinkRow(L("Check displays and audio again")) { checkAgain() }
                .disabled(checking)
        }, note: {
            // The desktop adds that computers cannot send a Dolby Vision
            // signal: the system player does here, on a display that shows it.
            Text(L("HDR is sent to the display only when the system itself runs in HDR. Dolby Vision is sent to the display only by the system player, on a display that supports it; otherwise it is processed locally and shown as HDR10 or SDR."))
        })
        .task { caps = await app.capabilities.report() }
    }

    /// "Graphics decoders on this computer: …" ("this device" off macOS, as R-T13-2).
    private func decodersNote(_ video: VideoCapabilities) -> String {
        let list = video.hardwareProbeOK
            ? (video.hardwareDecoders.isEmpty ? L("none") : video.hardwareDecoders.map(\.profile).joined(separator: ", "))
            : L("not detectable on this platform yet")
        #if os(macOS)
        return L("Graphics decoders on this computer: \(list)")
        #else
        return L("Graphics decoders on this device: \(list)")
        #endif
    }

    /// `capabilities(true)`: probes again, then says so.
    private func checkAgain() {
        checking = true
        Task {
            caps = await app.capabilities.refresh()
            checking = false
            app.show(L("Displays and audio checked again"))
        }
    }
}
