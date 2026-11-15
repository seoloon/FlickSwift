import FlickCore
import FlickPlayback

/// Runtime reconciliation. Port of `DESK/crates/player/src/reconcile.rs`.
///
/// The decision is made from *server metadata*, which can be wrong
/// (validated: Jellyfin 12.1 labels a PQ/BT.2020 HEVC file as SDR). Once the
/// engine has opened the stream, what it reports is authoritative. These
/// pure functions compare both and produce corrections and reasons.
public enum Reconcile {
    /// Transfer characteristic reported by mpv (`video-params/gamma`).
    public static func isHDRTransfer(_ gamma: String) -> Bool {
        gamma == "pq" || gamma == "hlg"
    }

    /// A corrected video plan when the stream's real transfer function
    /// contradicts the plan built from metadata.
    public static func video(decision: PlaybackDecision, observedGamma: String, display: DisplayCapabilities?, settings: Settings) -> (VideoOutputPlan, DecisionReason)? {
        let actualHDR = isHDRTransfer(observedGamma)
        let plannedHDR: Bool
        switch decision.video {
        case .hdrPassthrough, .toneMapToSDR, .dolbyVisionReshape: plannedHDR = true
        case .sdr: plannedHDR = false
        case .serverDetermined: return nil
        }
        guard actualHDR != plannedHDR else { return nil }
        let label = observedGamma == "hlg" ? "HLG" : "HDR10"
        guard actualHDR else {
            return (
                .sdr,
                DecisionReason(code: ReasonCode.metadataMismatch, severity: .info, message: "Server metadata announced HDR but the stream is SDR (\(observedGamma))")
            )
        }
        let plan: VideoOutputPlan
        if display?.hdr.isActive == true && settings.video.hdr == .auto {
            plan = .hdrPassthrough(format: label)
        } else {
            let why: String
            switch display?.hdr {
            case .supportedButOff?: why = "display HDR is off in the OS"
            case .unsupported?: why = "display is not HDR capable"
            case _ where settings.video.hdr == .forceSDR: why = "HDR disabled in settings"
            default: why = "display HDR state unknown"
            }
            plan = .toneMapToSDR(reason: why)
        }
        return (
            plan,
            DecisionReason(code: ReasonCode.metadataMismatch, severity: .degraded, message: "Server metadata announced SDR but the stream signals \(label) (\(observedGamma)); output corrected")
        )
    }

    /// Hardware decoding expected but the engine fell back to software
    /// (`current` is mpv's `hwdec-current`).
    public static func hwdec(decision: PlaybackDecision, current: String) -> DecisionReason? {
        guard decision.hardwareDecode == true, current == "no" else { return nil }
        return DecisionReason(code: ReasonCode.hwdecFallback, severity: .degraded, message: "The GPU decoder rejected this stream (profile/level/resolution); decoding on the CPU")
    }

    /// The receiver refused the bitstream after the driver accepted it (EDID
    /// mismatch, AVR off, HDMI switch in between): fall back to PCM.
    public static func bitstreamFailed(decision: PlaybackDecision) -> DecisionReason? {
        guard case let .bitstream(format, device, _) = decision.audio else { return nil }
        return DecisionReason(code: ReasonCode.bitstreamRuntimeFailure, severity: .degraded, message: "\(device) did not accept the \(format.mpvName) bitstream when opened; switched to PCM")
    }
}
