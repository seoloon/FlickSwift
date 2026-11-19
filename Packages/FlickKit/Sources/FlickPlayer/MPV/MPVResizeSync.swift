import Foundation

/// Makes mpv's picture follow its layer (R-T16-2): a window resized, full
/// screen entered or left, an iPad or iPhone rotated.
///
/// ## Why mpv does not follow on its own
/// MPVKit's `context_moltenvk` (patch `0001-player-add-moltenvk-context`,
/// mpv 0.41) reads the layer's `drawableSize` only when the VO is
/// configured (`moltenvk_reconfig` → `ra_vk_ctx_resize`, which sets
/// `vo->dwidth` / `vo->dheight`); its `control` returns `VO_NOTIMPL`, so no
/// resize event ever reaches the VO. When the drawable changes, libplacebo
/// does recreate the swapchain at the new size (MoltenVK reports it out of
/// date), but `vo_gpu_next` keeps placing the picture in the rectangle of
/// the old size (`apply_crop(&target, p->dst, …)`, `p->dst` from
/// `vo->dwidth`): too small, pinned to a corner. mpv's only public way to
/// re-read the size, `VOCTRL_EXTERNAL_RESIZE`, is sent when
/// `android-surface-size` or `d3d11-composition-size` change, and both
/// options are compiled out of this build.
///
/// ## What this does instead
/// mpv reconfigures the VO whenever the parameters of the frames it shows
/// change (`write_video`: `mp_image_params_static_equal`). A resize nudges
/// the display aspect by one pixel of width (`video-aspect-override`,
/// `nudging`); once `video-out-params` shows another shape, the VO was
/// reconfigured at the layer's new size, and the option is given back
/// (`restoring`, a second reconfigure). The nudged frames last a frame or
/// two and differ by 1/width (0.05 % at 1080p); the position is kept
/// (paused, mpv redraws by a refresh seek; a pause during a cycle asks for
/// one, `needsRefresh`). A resize during a cycle runs another one after it.
///
/// `video-aspect-override` rather than `video-crop`: the decoder applies the
/// aspect to every frame it decodes after the change (its options are read
/// on its own thread before each step), so the refresh seek of a paused
/// title always brings a changed frame. `video-crop` is read by the player
/// from the VO's copy of the options, which the VO thread updates on its
/// own time: a paused title could redraw before it and never reconfigure
/// (seen in `theVideoOutputFollowsALayerResize`).
///
/// Pure: the worker feeds it the layer's changes and each
/// `MPV_EVENT_VIDEO_RECONFIG` (with `video-out-params` read then), and sets
/// the `video-aspect-override` values it returns.
struct MPVResizeSync: Sendable {
    /// The VO's frame shape (`video-out-params`): size, display size, pixel
    /// aspect.
    struct Shape: Equatable, Sendable {
        var w: Int
        var h: Int
        var dw: Int
        var dh: Int
        var par: Double

        /// What `video-out-params` reports; `nil` without a configured VO.
        init?(videoOutParams node: MPVNode?) {
            guard let node, let w = node["w"]?.asInt, let h = node["h"]?.asInt,
                  let dw = node["dw"]?.asInt, let dh = node["dh"]?.asInt, let par = node["par"]?.asDouble,
                  w > 0, h > 0, dw > 0, dh > 0, par > 0 else { return nil }
            self.init(w: w, h: h, dw: dw, dh: dh, par: par)
        }

        init(w: Int, h: Int, dw: Int, dh: Int, par: Double) {
            self.w = w
            self.h = h
            self.dw = dw
            self.dh = dh
            self.par = par
        }

        /// The `video-aspect-override` that shows this shape one pixel
        /// wider. mpv's aspect is the frame's (`w / h`) times the pixel
        /// aspect: here the current pixel aspect times `(dw + 1) / dw`.
        /// `nil` outside the option's range (0, 10].
        var nudgedAspect: Double? {
            let aspect = par * Double(w) / Double(h) * Double(dw + 1) / Double(dw)
            return aspect.isFinite && aspect > 0 && aspect <= 10 ? aspect : nil
        }
    }

    enum Phase: Equatable, Sendable {
        case idle
        /// The aspect was nudged; the VO still shows `from`.
        case nudging(from: Shape)
        /// The aspect was given back; the VO still shows `seen`.
        case restoring(seen: Shape?)
    }

    /// `video-aspect-override` outside a cycle: the user's extra option,
    /// else mpv's default (`no`).
    let restore: String
    private(set) var phase: Phase = .idle
    /// The layer changed since the last cycle began.
    private(set) var pending = false
    /// What the VO shows, as of the last reconfigure.
    private var shown: Shape?

    init(restore: String = "no") {
        self.restore = restore
    }

    /// The layer's drawable changed size.
    mutating func resized() -> [String] {
        pending = true
        return advance()
    }

    /// mpv reconfigured its video (`MPV_EVENT_VIDEO_RECONFIG`); `shape` is
    /// what `video-out-params` showed then.
    mutating func reconfigured(_ shape: Shape?) -> [String] {
        shown = shape
        switch phase {
        case .idle:
            return advance()
        case .nudging(let from):
            // Another event of the same frames: the nudged ones are to come.
            guard shape != from else { return [] }
            phase = .restoring(seen: shape)
            return [restore]
        case .restoring(let seen):
            guard shape != seen else { return [] }
            phase = .idle
            return advance()
        }
    }

    /// The title paused. mpv redraws a paused title when an image option
    /// changes (a refresh seek), not when it pauses after the change: frames
    /// decoded with the new value then wait behind the paused one, and the
    /// VO never reconfigures. `true`: a cycle is under way, ask for a
    /// refresh (`seek 0 relative+exact`).
    func needsRefresh(paused: Bool) -> Bool {
        paused && phase != .idle
    }

    /// A new file, or none: the next VO configuration reads the layer's size
    /// anyway. A cycle under way gives the option back.
    mutating func reset() -> [String] {
        pending = false
        shown = nil
        defer { phase = .idle }
        return phase == .idle ? [] : [restore]
    }

    private mutating func advance() -> [String] {
        guard phase == .idle, pending, let shown, let aspect = shown.nudgedAspect else { return [] }
        pending = false
        phase = .nudging(from: shown)
        return [String(format: "%.9f", aspect)]
    }
}
