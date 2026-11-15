#if DEBUG
// Chantier 2, Task 1: the MPVKit spike. Plays one file through mpv into an
// `MPVMetalLayer` and logs what mpv can do on this platform (results in
// docs/parity.md, "Spike MPVKit"). DEBUG only; Task 10 deletes this folder.
//
// Launch arguments (all logged to stderr with the "[spike]" prefix):
//   -FlickSpike <path | URL>       the file to play (a relative path is resolved against the app's home)
//   -FlickSpikeOpt key=value       extra mpv option, applied after the defaults (repeatable)
//   -FlickSpikeLog <level>         mpv log level forwarded to stderr (default "info")
//   -FlickSpikeShot <file.png>     mpv `screenshot-to-file … window` once playing (fails here: no image encoder in MPVKit)
//   -FlickSpikeToggleHint          flip `target-colorspace-hint` while playing, then read the target back
//   -FlickSpikeFilters             try the desktop's audio / video filter chains (LGPL build check)
//   -FlickSpikePiP                 vo=libmpv render API → CVPixelBuffer → AVSampleBufferDisplayLayer → PiP
//   -FlickSpikeQuit                exit once the probes are done
import AVFoundation
import Foundation
import Libmpv
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public enum MPVSpike {
    /// The file or URL given with `-FlickSpike`, or nil when the app should start normally.
    public static var target: String? { argument(after: "-FlickSpike") }

    static func argument(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func arguments(after flag: String) -> [String] {
        let args = ProcessInfo.processInfo.arguments
        return args.indices.filter { args[$0] == flag && $0 + 1 < args.count }.map { args[$0 + 1] }
    }

    static func flag(_ name: String) -> Bool { ProcessInfo.processInfo.arguments.contains(name) }

    static func log(_ line: String) {
        FileHandle.standardError.write(Data("[spike] \(line)\n".utf8))
    }

    static func describe(_ status: CInt) -> String {
        status >= 0 ? "ok" : "\(status) \(String(cString: mpv_error_string(status)))"
    }

    /// `DESK/crates/player/src/engine.rs` init options, in order.
    static let desktopOptions: [(String, String)] = [
        ("vo", "gpu-next"), ("idle", "yes"), ("keep-open", "yes"), ("osc", "no"), ("osd-level", "0"),
        ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"),
        ("cursor-autohide", "no"), ("terminal", "no"), ("config", "no"), ("ytdl", "no"),
        ("audio-client-name", "Flick"), ("cache", "yes"), ("track-auto-selection", "yes"),
        ("stop-screensaver", "yes"),
    ]

    /// The spike's own: MoltenVK into the `CAMetalLayer`, and no Lua at all. `load-scripts=no` alone is not
    /// enough: mpv still runs its built-in scripts (stats first) through LuaJIT, whose JIT pages are killed
    /// under the hardened runtime ("Code Signature Invalid", measured in Step 6). Every `load-*` goes off.
    static let spikeOptions: [(String, String)] = [
        ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"), ("hwdec", "auto-safe"), ("load-scripts", "no"),
        ("load-stats-overlay", "no"), ("load-console", "no"), ("load-auto-profiles", "no"), ("load-select", "no"),
        ("load-commands", "no"), ("load-positioning", "no"), ("load-context-menu", "no"),
    ]
}

/// The spike's whole window: the video, edge to edge.
public struct MPVSpikeView: View {
    private let target: String

    public init(target: String) {
        self.target = target
        MPVSpike.log("spike view for \(target)")
    }

    public var body: some View {
        SpikeSurface(target: target)
            .ignoresSafeArea()
            .background(Color.black)
    }
}

#if os(macOS)
private struct SpikeSurface: NSViewRepresentable {
    let target: String
    func makeNSView(context: Context) -> SpikeHostView { SpikeHostView(target: target) }
    func updateNSView(_ view: SpikeHostView, context: Context) {}
}

/// Layer-hosting view: its layer is the `MPVMetalLayer` mpv draws into.
final class SpikeHostView: NSView {
    let metalLayer = MPVMetalLayer()
    private let target: String
    private var player: SpikePlayer?

    init(target: String) {
        self.target = target
        super.init(frame: .zero)
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = NSColor.black.cgColor
        layer = metalLayer
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // A layer-hosting view is not always sent `layout()`: size changes come through here too.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layout()
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if player == nil, window != nil, bounds.width > 1, bounds.height > 1 {
            player = SpikePlayer(layer: metalLayer, target: target, host: self)
        }
    }
}
#else
private struct SpikeSurface: UIViewRepresentable {
    let target: String
    func makeUIView(context: Context) -> SpikeHostView { SpikeHostView(target: target) }
    func updateUIView(_ view: SpikeHostView, context: Context) {}
}

/// Its backing layer is the `MPVMetalLayer` mpv draws into.
final class SpikeHostView: UIView {
    override class var layerClass: AnyClass { MPVMetalLayer.self }
    var metalLayer: MPVMetalLayer { layer as! MPVMetalLayer }
    private let target: String
    private var player: SpikePlayer?

    init(target: String) {
        self.target = target
        super.init(frame: .zero)
        backgroundColor = .black
        metalLayer.framebufferOnly = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A CAMetalLayer-backed view keeps contentScaleFactor 1 unless told otherwise.
        contentScaleFactor = traitCollection.displayScale
        metalLayer.drawableSize = CGSize(width: bounds.width * contentScaleFactor, height: bounds.height * contentScaleFactor)
        if player == nil, window != nil, bounds.width > 1, bounds.height > 1 {
            player = SpikePlayer(layer: metalLayer, target: target, host: self)
        }
    }
}
#endif

/// One mpv core rendering into the layer, plus the probes. The libmpv client
/// API is thread-safe; the only mutable state (`restarted`) lives on `queue`.
final class SpikePlayer: @unchecked Sendable {
    let mpv: OpaquePointer
    let layer: MPVMetalLayer
    weak var host: SpikeHostView?
    private let queue = DispatchQueue(label: "flick.spike.mpv")
    private var restarted = false

    // Not `@MainActor`: the C wake-up callback below would inherit the isolation
    // and trap when mpv calls it from its own thread.
    init?(layer: MPVMetalLayer, target: String, host: SpikeHostView) {
        guard let handle = mpv_create() else { MPVSpike.log("mpv_create failed"); return nil }
        mpv = handle
        self.layer = layer
        self.host = host

        var options = MPVSpike.desktopOptions + MPVSpike.spikeOptions
        for extra in MPVSpike.arguments(after: "-FlickSpikeOpt") {
            guard let eq = extra.firstIndex(of: "=") else { continue }
            options.append((String(extra[..<eq]), String(extra[extra.index(after: eq)...])))
        }
        for (key, value) in options {
            let status = mpv_set_option_string(handle, key, value)
            if status < 0 { MPVSpike.log("option \(key)=\(value): \(MPVSpike.describe(status))") }
        }
        MPVSpike.log("options: " + options.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        MPVSpike.log("wid: \(MPVSpike.describe(mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)))")
        _ = mpv_request_log_messages(handle, MPVSpike.argument(after: "-FlickSpikeLog") ?? "info")
        let status = mpv_initialize(handle)
        MPVSpike.log("mpv_initialize: \(MPVSpike.describe(status))")
        guard status >= 0 else { mpv_terminate_destroy(handle); return nil }

        mpv_set_wakeup_callback(handle, { context in
            guard let context else { return }
            Unmanaged<SpikePlayer>.fromOpaque(context).takeUnretainedValue().wake()
        }, Unmanaged.passUnretained(self).toOpaque())

        let resolved = target.contains("://") || target.hasPrefix("/") ? target : NSHomeDirectory() + "/" + target
        MPVSpike.log("loadfile \(resolved): \(MPVSpike.describe(command(["loadfile", resolved, "replace"])))")
    }

    deinit {
        mpv_set_wakeup_callback(mpv, nil, nil)
        mpv_terminate_destroy(mpv)
    }

    // MARK: mpv access

    @discardableResult
    func command(_ args: [String]) -> CInt {
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for pointer in cargs { free(UnsafeMutablePointer(mutating: pointer)) } }
        return mpv_command(mpv, &cargs)
    }

    func string(_ name: String) -> String? {
        guard let value = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }

    /// One string field of each entry of a list property (`encoder-list` entries carry `codec` and `driver`).
    func names(in property: String, field: String) -> [String] {
        var node = mpv_node()
        guard mpv_get_property(mpv, property, MPV_FORMAT_NODE, &node) >= 0 else { return [] }
        defer { mpv_free_node_contents(&node) }
        guard node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list?.pointee else { return [] }
        var names: [String] = []
        for i in 0..<Int(list.num) {
            let item = list.values[i]
            guard item.format == MPV_FORMAT_NODE_MAP, let map = item.u.list?.pointee else { continue }
            for j in 0..<Int(map.num) where String(cString: map.keys[j]!) == field {
                if map.values[j].format == MPV_FORMAT_STRING, let s = map.values[j].u.string { names.append(String(cString: s)) }
            }
        }
        return names
    }

    // MARK: events

    private func wake() { queue.async { self.drain() } }

    private func drain() {
        while let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_LOG_MESSAGE:
                if let message = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee {
                    let text = String(cString: message.text).trimmingCharacters(in: .newlines)
                    MPVSpike.log("mpv[\(String(cString: message.prefix))] \(String(cString: message.level)): \(text)")
                }
            case MPV_EVENT_END_FILE:
                if let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee {
                    MPVSpike.log("end-file reason=\(end.reason.rawValue) error=\(MPVSpike.describe(end.error))")
                }
            case MPV_EVENT_VIDEO_RECONFIG:
                MPVSpike.log("video-reconfig gamma=\(string("video-params/gamma") ?? "-") primaries=\(string("video-params/primaries") ?? "-")")
            case MPV_EVENT_PLAYBACK_RESTART:
                MPVSpike.log("playback-restart")
                if !restarted {
                    restarted = true
                    DispatchQueue.global().async { self.runProbes() }
                }
            default:
                MPVSpike.log("event \(String(cString: mpv_event_name(event.event_id)))")
            }
        }
    }

    // MARK: probes

    private static let stateProperties = [
        "mpv-version", "ffmpeg-version", "libass-version", "current-vo", "current-gpu-context", "gpu-api", "gpu-context",
        "hwdec", "hwdec-current", "hwdec-interop", "video-codec", "video-format",
        "video-params/pixelformat", "video-params/hw-pixelformat", "video-params/w", "video-params/h",
        "video-params/gamma", "video-params/primaries", "video-params/colormatrix", "video-params/sig-peak",
        "video-target-params/gamma", "video-target-params/primaries", "video-target-params/sig-peak",
        "target-trc", "target-prim", "target-peak", "target-colorspace-hint",
        "display-fps", "container-fps", "estimated-vf-fps", "duration", "chapters", "chapter-list/0/title",
        "current-ao", "audio-codec-name", "audio-params/channel-count",
        "option-info/vo/choices", "option-info/gpu-api/choices", "option-info/gpu-context/choices",
        "option-info/hwdec/choices", "option-info/ao/choices",
    ]

    private static let motionProperties = [
        "time-pos", "estimated-frame-number", "frame-drop-count", "decoder-frame-drop-count",
        "vo-delayed-frame-count", "estimated-vf-fps", "display-fps",
    ]

    private func logProperties(_ names: [String], _ tag: String) {
        for name in names { MPVSpike.log("\(tag) \(name) = \(string(name) ?? "<unavailable>")") }
    }

    private func runProbes() {
        Thread.sleep(forTimeInterval: 2)
        logProperties(Self.stateProperties, "probe")
        logDisplay("display")
        logProperties(Self.motionProperties, "motion@2s")
        Thread.sleep(forTimeInterval: 2)
        logProperties(Self.motionProperties, "motion@4s")
        if let shot = MPVSpike.argument(after: "-FlickSpikeShot") {
            MPVSpike.log("screenshot-to-file \(shot) window: \(MPVSpike.describe(command(["screenshot-to-file", shot, "window"])))")
        }
        if MPVSpike.flag("-FlickSpikeToggleHint") { toggleHint() }
        if MPVSpike.flag("-FlickSpikeFilters") { probeFilters() }
        if MPVSpike.flag("-FlickSpikePiP"), let target = MPVSpike.target {
            let resolved = target.contains("://") || target.hasPrefix("/") ? target : NSHomeDirectory() + "/" + target
            SpikePiPProbe.run(url: resolved, host: self)
        }
        logProperties(Self.motionProperties, "motion@end")
        MPVSpike.log("probes done")
        if MPVSpike.flag("-FlickSpikeQuit") {
            Thread.sleep(forTimeInterval: 0.5)
            exit(0)
        }
    }

    /// The screen's EDR headroom and what the layer ended up with.
    private func logDisplay(_ tag: String) {
        let done = DispatchSemaphore(value: 0)
        let layer = self.layer
        Task { @MainActor in
            #if os(macOS)
            let screen = NSScreen.main
            MPVSpike.log("\(tag) NSScreen.main maximumPotentialEDR=\(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? -1) maximumEDR=\(screen?.maximumExtendedDynamicRangeColorComponentValue ?? -1) referenceEDR=\(screen?.maximumReferenceExtendedDynamicRangeColorComponentValue ?? -1)")
            #elseif os(iOS)
            let screen = self.host?.window?.windowScene?.screen
            MPVSpike.log("\(tag) UIScreen potentialEDRHeadroom=\(screen?.potentialEDRHeadroom ?? -1) currentEDRHeadroom=\(screen?.currentEDRHeadroom ?? -1)")
            #endif
            #if !os(tvOS)
            MPVSpike.log("\(tag) layer wantsEDR=\(layer.wantsExtendedDynamicRangeContent)")
            #endif
            MPVSpike.log("\(tag) layer pixelFormat=\(layer.pixelFormat.rawValue) colorspace=\(layer.colorspace.flatMap { $0.name as String? } ?? "nil") drawable=\(layer.drawableSize)")
            MPVSpike.log("\(tag) AVPlayer.eligibleForHDRPlayback=\(AVPlayer.eligibleForHDRPlayback)")
            done.signal()
        }
        done.wait()
    }

    /// `colorspaceHintAtRuntime`: does flipping the hint while playing change the output target?
    private func toggleHint() {
        let before = string("target-colorspace-hint") ?? "?"
        let flipped = before == "yes" ? "no" : "yes"
        logProperties(["video-target-params/gamma", "video-target-params/primaries"], "hint=\(before)")
        let status = mpv_set_property_string(mpv, "target-colorspace-hint", flipped)
        MPVSpike.log("set target-colorspace-hint=\(flipped) at runtime: \(MPVSpike.describe(status))")
        Thread.sleep(forTimeInterval: 2)
        logProperties(["target-colorspace-hint", "video-target-params/gamma", "video-target-params/primaries"], "hint=\(flipped)")
        logDisplay("hint=\(flipped)")
        logProperties(Self.motionProperties, "hint=\(flipped)")
    }

    /// The desktop's chains (`DESK/crates/player/src/options.rs`), plus a filter that does not exist as a control.
    private func probeFilters() {
        let chains: [(String, String)] = [
            ("af", "lavfi=[acompressor=threshold=0.08:ratio=4:attack=20:release=250]"),
            ("af", "lavfi=[loudnorm=I=-16:TP=-1.5:LRA=11]"),
            ("af", "lavfi=[volume=6.02dB,alimiter=limit=0.97:level=0]"),
            ("af", "lavfi=[volume=6.02dB]"),
            ("af", "lavcac3enc"),
            ("vf", "lavfi=[scale=w=-2:h='min(ih,720)']"),
            ("af", "lavfi=[flicknosuchfilter]"),
        ]
        for (property, chain) in chains {
            let status = mpv_set_property_string(mpv, property, chain)
            Thread.sleep(forTimeInterval: 1)
            MPVSpike.log("filter \(property)=\(chain): set \(MPVSpike.describe(status)), now \(property)=\(string(property) ?? "?")")
            mpv_set_property_string(mpv, property, "")
        }
        let encoders = names(in: "encoder-list", field: "codec")
        MPVSpike.log("encoder-list: \(encoders.count) entries, ac3=\(encoders.contains("ac3")) eac3=\(encoders.contains("eac3")) png=\(encoders.contains("png")): \(encoders.joined(separator: ","))")
    }
}

#endif
