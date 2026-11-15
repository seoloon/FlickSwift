import Testing
import FlickCore
@testable import FlickPlayer

// Port of `DESK/crates/player/src/reconcile.rs` tests.

private func decision(_ video: VideoOutputPlan) -> PlaybackDecision {
    PlaybackDecision(
        label: .directPlay,
        sourceID: "s",
        delivery: .direct,
        videoStream: 0,
        audioStream: nil,
        video: video,
        audio: .bitstream(format: .trueHD, device: "AVR", reencoded: false),
        subtitles: .none,
        hardwareDecode: true,
        reasons: []
    )
}

private func display(_ hdr: HDRState) -> DisplayCapabilities {
    DisplayCapabilities(id: "d", name: "TV", isPrimary: true, width: 3840, height: 2160, hdr: hdr)
}

@Suite struct ReconcileTests {
    @Test func sdrMetadataButPQStreamIsCorrectedToTonemap() throws {
        // Exactly the Jellyfin 12.1 case observed with the HDR10 corpus file.
        let (plan, why) = try #require(Reconcile.video(decision: decision(.sdr), observedGamma: "pq", display: display(.supportedButOff), settings: Settings()))
        guard case .toneMapToSDR = plan else {
            Issue.record("expected a tone-map plan, got \(plan)")
            return
        }
        #expect(why.code == "metadata-mismatch")
    }

    @Test func sdrMetadataButPQStreamOnHDRDisplayBecomesPassthrough() throws {
        let active = display(.active(maxLuminance: 1000, minLuminance: nil, maxFullFrameLuminance: nil))
        let (plan, _) = try #require(Reconcile.video(decision: decision(.sdr), observedGamma: "pq", display: active, settings: Settings()))
        #expect(plan == .hdrPassthrough(format: "HDR10"))
    }

    @Test func consistentMetadataNeedsNoCorrection() {
        #expect(Reconcile.video(decision: decision(.sdr), observedGamma: "bt.1886", display: nil, settings: Settings()) == nil)
        let tm = VideoOutputPlan.toneMapToSDR(reason: "x")
        #expect(Reconcile.video(decision: decision(tm), observedGamma: "pq", display: nil, settings: Settings()) == nil)
    }

    @Test func hwdecAndBitstreamFallbacksAreReported() throws {
        let d = decision(.sdr)
        #expect(Reconcile.hwdec(decision: d, current: "no") != nil)
        #expect(Reconcile.hwdec(decision: d, current: "videotoolbox") == nil)
        let failed = try #require(Reconcile.bitstreamFailed(decision: d))
        #expect(failed.message.contains("truehd"))
        #expect(failed.code == "bitstream-runtime-failure")
    }
}
