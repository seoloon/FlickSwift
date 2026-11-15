#if DEBUG
// Chantier 2, Task 1, Step 5 (PiP, capped at half a day): can mpv feed the
// system PiP? Path tried: a second core with `vo=libmpv` and the software
// render API → BGRA `CVPixelBuffer` → `CMSampleBuffer` →
// `AVSampleBufferDisplayLayer` → `AVPictureInPictureController(contentSource:)`.
// Logs the render cost per frame at 360p (a PiP window), 1080p and 2160p, and what PiP says.
// Not production code: Task 10 deletes this folder.
import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import Foundation
import Libmpv
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum SpikePiPProbe {
    /// Signals when mpv has a new frame for the render API.
    private final class Wakeup: @unchecked Sendable { let frames = DispatchSemaphore(value: 0) }

    static func run(url: String, host: SpikePlayer) {
        guard let mpv = mpv_create() else { MPVSpike.log("pip: mpv_create failed"); return }
        defer { mpv_terminate_destroy(mpv) }
        for (key, value) in [("config", "no"), ("terminal", "no"), ("vo", "libmpv"), ("hwdec", "auto-copy-safe"),
                             ("ao", "null"), ("keep-open", "yes"), ("load-scripts", "no"), ("loop-file", "inf")] {
            let status = mpv_set_option_string(mpv, key, value)
            if status < 0 { MPVSpike.log("pip: option \(key)=\(value): \(MPVSpike.describe(status))") }
        }
        _ = mpv_request_log_messages(mpv, "warn")
        guard mpv_initialize(mpv) >= 0 else { MPVSpike.log("pip: mpv_initialize failed"); return }

        let api = strdup("sw")
        defer { free(api) }
        var createParams = [mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: api),
                            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)]
        var context: OpaquePointer?
        let created = mpv_render_context_create(&context, mpv, &createParams)
        MPVSpike.log("pip: mpv_render_context_create(sw): \(MPVSpike.describe(created))")
        guard created >= 0, let context else { return }
        defer { mpv_render_context_free(context) }
        let wakeup = Wakeup()
        let box = Unmanaged.passRetained(wakeup)
        defer { box.release() }
        mpv_render_context_set_update_callback(context, { pointer in
            guard let pointer else { return }
            Unmanaged<Wakeup>.fromOpaque(pointer).takeUnretainedValue().frames.signal()
        }, box.toOpaque())

        var args: [UnsafePointer<CChar>?] = ["loadfile", url].map { UnsafePointer(strdup($0)) } + [nil]
        defer { for pointer in args { free(UnsafeMutablePointer(mutating: pointer)) } }
        MPVSpike.log("pip: loadfile: \(MPVSpike.describe(mpv_command(mpv, &args)))")

        let pip = PiPSurface.make(on: host)
        for (width, height) in [(640, 360), (1920, 1080), (3840, 2160)] {
            measure(context, wakeup: wakeup, width: width, height: height, frames: 90, into: pip)
        }
        pip.report()
        drainLog(mpv)
    }

    /// Renders `frames` frames at `width`×`height` into BGRA buffers, enqueues them, logs the cost.
    private static func measure(_ context: OpaquePointer, wakeup: Wakeup, width: Int, height: Int, frames: Int, into pip: PiPSurface) {
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ] as CFDictionary, &pool)
        guard let pool else { MPVSpike.log("pip: no pixel buffer pool"); return }
        let size = UnsafeMutablePointer<Int32>.allocate(capacity: 2)
        let stride = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        let format = strdup("bgr0")
        defer { size.deallocate(); stride.deallocate(); free(format) }
        size[0] = Int32(width)
        size[1] = Int32(height)

        var rendered = 0, renderTime = 0.0, worst = 0.0
        let started = Date()
        while rendered < frames, Date().timeIntervalSince(started) < 20 {
            guard wakeup.frames.wait(timeout: .now() + 1) == .success else { continue }
            guard mpv_render_context_update(context) & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 else { continue }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            stride.pointee = CVPixelBufferGetBytesPerRow(buffer)
            var params = [
                mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: size),
                mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: format),
                mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: stride),
                mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: CVPixelBufferGetBaseAddress(buffer)),
                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
            ]
            let t0 = Date()
            let status = mpv_render_context_render(context, &params)
            let cost = Date().timeIntervalSince(t0)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard status >= 0 else { MPVSpike.log("pip: render failed: \(MPVSpike.describe(status))"); return }
            rendered += 1
            renderTime += cost
            worst = max(worst, cost)
            pip.enqueue(buffer)
        }
        let wall = Date().timeIntervalSince(started)
        MPVSpike.log(String(format: "pip: sw render %dx%d: %d frames in %.2f s wall, mean %.1f ms, worst %.1f ms per frame (%.1f fps of render capacity)",
                            width, height, rendered, wall, rendered > 0 ? renderTime / Double(rendered) * 1000 : 0, worst * 1000,
                            renderTime > 0 ? Double(rendered) / renderTime : 0))
    }

    private static func drainLog(_ mpv: OpaquePointer) {
        while let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            if event.event_id == MPV_EVENT_LOG_MESSAGE,
               let message = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee {
                MPVSpike.log("pip: mpv[\(String(cString: message.prefix))] \(String(cString: message.text).trimmingCharacters(in: .newlines))")
            }
        }
    }
}

/// The sample-buffer layer (a thumbnail in the window's corner) and its PiP controller.
private final class PiPSurface: NSObject, @unchecked Sendable {
    /// Made on the main thread: Core Animation aborts on a layer created elsewhere.
    private var layer: AVSampleBufferDisplayLayer?
    private var controller: AVPictureInPictureController?
    private var renderer: AVSampleBufferVideoRenderer?
    private var enqueued = 0
    private var failure: String?

    static func make(on host: SpikePlayer) -> PiPSurface {
        let surface = PiPSurface()
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let layer = AVSampleBufferDisplayLayer()
            surface.layer = layer
            layer.frame = CGRect(x: 16, y: 16, width: 320, height: 180)
            layer.videoGravity = .resizeAspect
            layer.backgroundColor = CGColor(gray: 0.2, alpha: 1)
            surface.renderer = layer.sampleBufferRenderer
            #if os(macOS)
            host.host?.layer?.addSublayer(layer)
            #else
            host.host?.layer.addSublayer(layer)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            MPVSpike.log("pip: AVPictureInPictureController.isPictureInPictureSupported=\(AVPictureInPictureController.isPictureInPictureSupported())")
            let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: surface)
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = surface
            surface.controller = controller
            done.signal()
        }
        done.wait()
        return surface
    }

    func enqueue(_ buffer: CVPixelBuffer) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer?.enqueue(sample)
        enqueued += 1
    }

    /// Whether PiP becomes possible with real frames in the layer, and whether it starts.
    func report() {
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            guard let controller = self.controller else {
                MPVSpike.log("pip: enqueued=\(self.enqueued), no AVPictureInPictureController on this device")
                done.signal()
                return
            }
            MPVSpike.log("pip: enqueued=\(self.enqueued) renderer status=\(self.renderer?.status.rawValue ?? -1) error=\(self.renderer?.error.map { "\($0)" } ?? "nil")")
            MPVSpike.log("pip: isPictureInPicturePossible=\(controller.isPictureInPicturePossible)")
            controller.startPictureInPicture()
            try? await Task.sleep(for: .seconds(3))
            MPVSpike.log("pip: after startPictureInPicture isPictureInPictureActive=\(controller.isPictureInPictureActive) failure=\(self.failure ?? "none")")
            done.signal()
        }
        done.wait()
    }
}

extension PiPSurface: AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        MPVSpike.log("pip: render size \(newRenderSize.width)x\(newRenderSize.height)")
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime) async {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        failure = "\(error)"
        MPVSpike.log("pip: failed to start: \(error)")
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MPVSpike.log("pip: did start")
    }
}
#endif
