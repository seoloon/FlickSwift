import Foundation
import QuartzCore
import Synchronization
import os
import FlickCore
import FlickNet
import FlickCapabilities
#if os(iOS) || os(tvOS)
import UIKit
#endif

/// The mpv engine on MPVKit. Port of `DESK/crates/player/src/engine.rs` and
/// of `command`, `apply_settings`, `stats` and `live_timing` in
/// `DESK/crates/player/src/lib.rs`.
///
/// ## Threads (R-T10-1)
/// No libmpv call ever runs on the main thread. `MPVMetalLayer` makes mpv's vo
/// thread wait on main, and any synchronous libmpv call waits on the core,
/// which can wait on the vo thread: a call from main could deadlock. So:
/// - `load`, `send`, `apply`, `stop` and `shutdown` validate on the main actor,
///   then hand the work to the engine's serial queue, which only enqueues
///   asynchronous requests (`mpv_set_property_async`, `mpv_command_async`).
///   Their errors come back as reply events and are logged, redacted; a
///   failed `loadfile` ends the file with `endFileError`.
/// - The same queue creates and initialises the core, drains its events
///   (mpv's wakeup callback schedules it), and destroys it.
/// - `stats()` and `liveTiming()` read caches under a lock that is never
///   held across a libmpv call. `liveTiming()` holds the last observed
///   values (no estimate forward: the UI interpolates). `stats()` returns the
///   last measured values and starts one asynchronous refresh unless one is
///   in flight: a reader sees the previous refresh, and the first read is empty.
///
/// ## Lifetime
/// `shutdown()` (or the engine going away) sends `quit`, then releases the
/// core on the queue: `MPVHandle.deinit` destroys it once. The layer stays
/// alive until then (mpv draws into it by pointer) and is released on main.
///
/// ## Hosting (Task 14, `PlayerSurface`)
/// The view hosting `videoLayer` keeps its `drawableSize` in pixels; on iOS
/// and tvOS it sets `contentScaleFactor = traitCollection.displayScale`
/// (a `CAMetalLayer`-backed view keeps 1 otherwise: spike).
///
/// ## Resizes (R-T16-2)
/// mpv reads the layer's size only when its VO is configured. Each change
/// of `drawableSize` (`MPVMetalLayer.onDrawableSizeChange`) reaches the
/// queue, where `MPVResizeSync` makes the VO configure itself again through
/// `video-aspect-override` (see there for why there is no other way in this
/// build).
@MainActor
public final class MPVEngine: PlayerEngine {
    public let kind = EngineKind.mpv
    public let events: AsyncStream<EngineEvent>
    /// The layer mpv draws into (`wid`).
    public let metalLayer: MPVMetalLayer
    public var videoLayer: CALayer { metalLayer }
    /// mpv offers no Picture in Picture on any platform yet (D2, spike).
    public var pictureInPicture: PictureInPictureSource? { nil }
    /// The per-file properties of the current title, auth headers `<redacted>`.
    public private(set) var appliedOptions: [AppliedOption] = []

    private let worker: MPVWorker
    private let observers = TaskBag()
    /// The roots mpv verifies HTTPS servers against (`nil`: the system's).
    private var trustAnchors: URL?
    private var running = true
    /// The loaded title's picture height (`MPVOptions.limits`); `nil` when
    /// unknown, interlaced (its deinterlacer needs frames in memory) or stopped.
    private var videoHeight: Int?

    /// Starts a core rendering into a new `MPVMetalLayer`, with the init
    /// options (`MPVOptions.initOptions`) and the settings' base properties.
    /// The start runs on the engine's queue; a failure makes `load` throw (or
    /// end the file it queued). `capabilityNotes` receives what the
    /// `decoder-list` check found (for `CapabilityManager.add(notes:)`). The
    /// check runs once per process, for the first engine given a callback:
    /// an engine without one (`nil`) leaves it to the next engine that has one.
    ///
    /// `trustAnchors`: the bundled root certificates (FlickUI's), which mpv
    /// verifies servers against where GnuTLS has no system store
    /// (`MPVOptions.trustAnchors(bundled:)`, R-F-1).
    public convenience init(settings: Settings, fontsDir: URL? = nil, trustAnchors: URL? = nil, capabilityNotes: (@Sendable ([String]) -> Void)? = nil) {
        self.init(layer: MPVMetalLayer())
        self.trustAnchors = MPVOptions.trustAnchors(bundled: trustAnchors)
        let layer = metalLayer
        let wid = Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque())
        let options = MPVOptions.initOptions(extra: settings.advanced.extraMPVOptions, fontsDir: fontsDir) + [("wid", String(wid))]
        let base = MPVOptions.base(settings)
        let worker = self.worker
        worker.queue.async { worker.start(options: options, base: base, layer: layer, capabilityNotes: capabilityNotes) }
        observeAppLifecycle(inBackground: Self.appInBackground)
    }

    /// An engine on an existing client (tests inject a fake core).
    /// `inBackground`: the app is in the background as it is made.
    init(client: any MPVClient, inBackground: Bool = false, trustAnchors: URL? = nil) {
        metalLayer = MPVMetalLayer()
        self.trustAnchors = MPVOptions.trustAnchors(bundled: trustAnchors)
        (events, worker) = Self.makeWorker()
        let worker = self.worker
        worker.queue.async { worker.attach(client) }
        followLayerSize()
        observeAppLifecycle(inBackground: inBackground)
    }

    private init(layer: MPVMetalLayer) {
        metalLayer = layer
        (events, worker) = Self.makeWorker()
        followLayerSize()
    }

    /// Each new size of the drawable reaches the queue (R-T16-2).
    private func followLayerSize() {
        metalLayer.onDrawableSizeChange = { [weak worker] in
            guard let worker else { return }
            worker.queue.async { worker.surfaceResized() }
        }
    }

    private static func makeWorker() -> (AsyncStream<EngineEvent>, MPVWorker) {
        let (stream, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
        return (stream, MPVWorker(continuation: continuation))
    }

    deinit {
        observers.cancelAll()
        let worker = self.worker
        worker.queue.async { worker.close() }
    }

    // MARK: - PlayerEngine

    public func load(_ load: EngineLoad) throws(FlickError) {
        try ensureRunning()
        if let failure = worker.live.update({ $0.failure }) {
            throw .playback(FlickCode.plrInit.tag("The video engine failed to start (\(failure)). Restart Flick."))
        }
        let video = load.decision.videoStream.flatMap { i in load.source?.video.first { $0.index == i } }
        videoHeight = video.flatMap { $0.interlaced ? nil : $0.height }
        var props = MPVOptions.decision(load.decision, settings: load.settings, display: load.display, device: load.device, videoHeight: videoHeight)
        // Auth travels as HTTP headers, never in the URL (D6). A node array
        // avoids mpv's comma splitting (Jellyfin's header has commas).
        let headers = load.target.headers.sorted { $0.key < $1.key }.map { MPVNode.string("\($0.key): \($0.value)") }
        props.append(("http-header-fields", .array(headers)))
        // Certificates checked before those headers go out (R-F-1), the proxy (R-F-2).
        props.append(contentsOf: MPVOptions.network(load.settings.network, trustAnchors: trustAnchors))
        appliedOptions = props.map { name, value in
            let shown =
                switch name {
                case "http-header-fields": "<redacted>"
                case "http-proxy": MPVOptions.shownProxy(Self.display(value))
                default: Redact.tokens(Self.display(value))
                }
            return AppliedOption(name: name, value: shown)
        }
        let request = MPVWorker.Load(
            properties: props,
            url: load.target.url.absoluteString,
            // Server streams list the whole title from 0: the seek is ours.
            start: String(format: "start=%.3f", Double(load.startMs) / 1000),
            subtitles: load.target.externalSubtitles,
            secrets: (MPVEventLoop.secrets(fromHeaders: load.target.headers) + MPVOptions.proxySecrets(load.settings.network.proxy)).sorted { $0.count > $1.count }
        )
        let worker = self.worker
        worker.queue.async { worker.load(request) }
    }

    /// The desktop's bounds: volume 0…150, speed 0.25…4. A value that is not
    /// a number throws; nothing waits on the core.
    public func send(_ command: PlayerCommand) throws(FlickError) {
        if case .stop = command {
            stop()
            return
        }
        try ensureRunning()
        let op: MPVWorker.Op
        switch command {
        case .setPause(let paused): op = .set("pause", .flag(paused))
        case .togglePause: op = .command(["cycle", "pause"])
        case .seekAbsolute(let ms): op = .command(["seek", Self.seconds(ms), "absolute"])
        case .seekRelative(let ms): op = .command(["seek", Self.seconds(ms), "relative"])
        case .setVolume(let volume): op = .set("volume", .double(min(max(try Self.finite(volume, "volume"), 0), 150)))
        case .setMute(let muted): op = .set("mute", .flag(muted))
        case let .selectTrack(kind, engineID): op = .set(kind.mpvProperty, engineID.map { .int64(Int64($0)) } ?? .string("no"))
        case .setSpeed(let speed): op = .set("speed", .double(min(max(try Self.finite(speed, "speed"), 0.25), 4)))
        case .setSubtitleDelay(let ms): op = .set("sub-delay", .double(Double(ms) / 1000))
        case .setAudioDelay(let ms): op = .set("audio-delay", .double(Double(ms) / 1000))
        case .setFill(let fill): op = .set("panscan", .double(fill ? 1 : 0))
        case .stop: return
        }
        let worker = self.worker
        worker.queue.async { worker.perform(op) }
    }

    public func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool) {
        guard running else { return }
        let props = MPVOptions.runtime(settings, playing: playing, pip: pip, videoHeight: videoHeight)
        let worker = self.worker
        worker.queue.async { for (name, value) in props { worker.perform(.set(name, value)) } }
    }

    public func correctVideoOutput(_ plan: VideoOutputPlan, display: DisplayCapabilities?) {
        guard running else { return }
        let props = MPVOptions.videoTarget(plan, display: display)
        record(props)
        let worker = self.worker
        worker.queue.async { for (name, value) in props { worker.perform(.set(name, value)) } }
    }

    public func fallBackToPCM(exclusive: Bool) {
        guard running else { return }
        let props: MPVOptions.PropertyList = [("audio-spdif", .string("")), ("audio-exclusive", .flag(exclusive))]
        record(props)
        let worker = self.worker
        worker.queue.async {
            for (name, value) in props { worker.perform(.set(name, value)) }
            worker.perform(.command(["ao-reload"]))
        }
    }

    /// Keeps `appliedOptions` in step with a runtime change.
    private func record(_ props: MPVOptions.PropertyList) {
        for (name, value) in props {
            let shown = AppliedOption(name: name, value: Redact.tokens(Self.display(value)))
            if let i = appliedOptions.firstIndex(where: { $0.name == name }) {
                appliedOptions[i] = shown
            } else {
                appliedOptions.append(shown)
            }
        }
    }

    public func stats() -> LiveStats {
        let (stats, refresh) = worker.live.beginStatsRead()
        if refresh && running {
            let worker = self.worker
            worker.queue.async { worker.requestStats() }
        }
        return stats
    }

    public func liveTiming() -> LiveTiming? {
        worker.live.timing()
    }

    public func stop() {
        guard running else { return }
        videoHeight = nil
        worker.live.update {
            $0.loaded = false
            $0.position = nil
        }
        let worker = self.worker
        worker.queue.async { worker.stopFile() }
    }

    public func shutdown() {
        guard running else { return }
        running = false
        observers.cancelAll()
        let worker = self.worker
        worker.queue.async { worker.close() }
    }

    // MARK: - Background / foreground

    /// The app went to the background: no video decoding or drawing (the
    /// MPVKit demo's `vid=no`); audio goes on.
    public func enterBackground() {
        guard running else { return }
        let worker = self.worker
        worker.queue.async { worker.perform(.set("vid", .string("no"))) }
    }

    /// Back in the foreground: video again (`vid=auto`, as the demo).
    public func enterForeground() {
        guard running else { return }
        let worker = self.worker
        worker.queue.async { worker.perform(.set("vid", .string("auto"))) }
    }

    /// The app is in the background (iOS, tvOS): an engine made then (the
    /// next episode while only audio plays, a fallback) starts without video.
    private static var appInBackground: Bool {
        #if os(iOS) || os(tvOS)
        UIApplication.shared.applicationState == .background
        #else
        false
        #endif
    }

    /// Follows the app to the background and back. Made in the background,
    /// the engine starts there (`vid=no`, after the core's start on its
    /// queue); the next foreground brings video back.
    private func observeAppLifecycle(inBackground: Bool) {
        if inBackground { enterBackground() }
        #if os(iOS) || os(tvOS)
        let center = NotificationCenter.default
        observers.add(Task { [weak self] in
            for await _ in center.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in () }) {
                self?.enterBackground()
            }
        })
        observers.add(Task { [weak self] in
            for await _ in center.notifications(named: UIApplication.willEnterForegroundNotification).map({ _ in () }) {
                self?.enterForeground()
            }
        })
        #endif
    }

    // MARK: - Testing

    /// Returns once the engine's queue has run everything enqueued so far.
    func idle() async {
        let worker = self.worker
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in worker.queue.async { c.resume() } }
    }

    /// A property read on the engine's queue (real cores only; never on main).
    func property(_ name: String) async -> MPVNode? {
        let worker = self.worker
        return await withCheckedContinuation { (c: CheckedContinuation<MPVNode?, Never>) in
            worker.queue.async { c.resume(returning: worker.read(name)) }
        }
    }

    // MARK: - Helpers

    private func ensureRunning() throws(FlickError) {
        guard running else { throw .playback(FlickCode.plrNotRunning.tag("The video engine is not running. Restart Flick.")) }
    }

    private static func finite(_ value: Double, _ what: String) throws(FlickError) -> Double {
        guard value.isFinite else { throw .invalid(FlickCode.plrCommand.tag("The \(what) must be a number.")) }
        return value
    }

    private static func seconds(_ ms: Int) -> String {
        String(format: "%.3f", Double(ms) / 1000)
    }

    /// A property value as Technical Details shows it (the desktop's `display_node`).
    static func display(_ node: MPVNode) -> String {
        switch node {
        case .string(let s): s.isEmpty ? "(empty)" : s
        case .flag(let b): b ? "yes" : "no"
        case .int64(let i): String(i)
        case .double(let d): d.rounded() == d && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        case .array(let a): a.map(display).joined(separator: ", ")
        case .none: "(none)"
        case .map(let m): m.sorted { $0.key < $1.key }.map { "\($0.key)=\(display($0.value))" }.joined(separator: ", ")
        }
    }
}

/// The engine's queue side: owns the core and every libmpv call.
/// `@unchecked Sendable`: its mutable state is only touched on `queue`.
final class MPVWorker: @unchecked Sendable {
    enum Op: Sendable {
        case set(String, MPVNode)
        case command([String])
    }

    struct Load: Sendable {
        var properties: MPVOptions.PropertyList
        var url: String
        var start: String
        var subtitles: [ExternalSubtitle]
        var secrets: [String]
    }

    let queue = DispatchQueue(label: "com.seoloon.flick.mpv", qos: .userInitiated)
    let live = MPVLiveState()
    let loop: MPVEventLoop

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let log = Logger(subsystem: "com.seoloon.flick", category: "mpv")
    private var client: (any MPVClient)?
    private var layer: MPVMetalLayer?
    private var finished = false
    private var closed = false
    /// The VO follows the layer's size (R-T16-2).
    private var resize = MPVResizeSync()

    /// The `decoder-list` check runs for the first core of the process that
    /// has somewhere to send its note.
    private static let decoderListChecked = Mutex(false)

    init(continuation: AsyncStream<EngineEvent>.Continuation) {
        self.continuation = continuation
        loop = MPVEventLoop(live: live)
    }

    // MARK: Start

    func start(options: [(String, String)], base: MPVOptions.PropertyList, layer: MPVMetalLayer, capabilityNotes: (@Sendable ([String]) -> Void)?) {
        dispatchPrecondition(condition: .onQueue(queue))
        self.layer = layer
        guard !closed else { return }
        // A `video-aspect-override` among the user's extra options is what
        // a resize cycle gives back.
        resize = MPVResizeSync(restore: options.last { MPVOptions.optionBase($0.0) == "video-aspect-override" }?.1 ?? "no")
        do {
            let handle = try MPVHandle.create(options: options)
            try handle.initialize()
            try handle.requestLogMessages("warn")
            for name in MPVEventLoop.observed { try handle.observe(name) }
            if let capabilityNotes, Self.decoderListChecked.withLock({ done in defer { done = true }; return !done }),
               let note = MPVDecoders.note(decoderList: handle.property("decoder-list") ?? .none, expected: Probes.softwareVideoCodecs) {
                log.notice("\(note, privacy: .public)")
                capabilityNotes([note])
            }
            attach(handle)
            for (name, value) in base { perform(.set(name, value)) }
        } catch {
            let message = loop.redact(error.message)
            live.update { $0.failure = message }
            log.error("engine start failed: \(message, privacy: .public)")
        }
    }

    func attach(_ client: any MPVClient) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !closed else { return }
        self.client = client
        client.setWakeup { [weak self] in self?.wake() }
        drain()
    }

    // MARK: Events

    private func wake() {
        queue.async { [weak self] in self?.drain() }
    }

    private func drain() {
        guard let client, !finished else { return }
        loop.drain(client, raw: { event in
            switch event {
            case .videoReconfig(_, let shape):
                setAspect(resize.reconfigured(shape))
            case .propertyChange("pause", let value) where resize.needsRefresh(paused: value.asBool == true):
                send(["seek", "0", "relative+exact"], label: "seek (redraw for a resize)")
            default:
                break
            }
        }, emit: { deliver($0) })
    }

    // MARK: Resizes (R-T16-2)

    /// The layer's drawable changed size: the VO reads it again.
    func surfaceResized() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !closed else { return }
        setAspect(resize.resized())
    }

    private func setAspect(_ values: [String]) {
        for value in values { perform(.set("video-aspect-override", .string(value))) }
    }

    private func deliver(_ event: EngineEvent) {
        guard !finished else { return }
        continuation.yield(event)
        switch event {
        case .fileLoaded:
            // External subtitles only once the file is open (desktop), and
            // only those of the `loadfile` that brought this file.
            for sub in loop.takeLoadedSubtitles() {
                let url = sub.url.absoluteString
                send(["sub-add", url, "auto", sub.title ?? "", sub.language ?? ""], label: "sub-add \(url)")
            }
        case .shutdown:
            finished = true
            continuation.finish()
        default:
            break
        }
    }

    // MARK: Requests (asynchronous)

    func load(_ request: Load) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !closed else { return }
        loop.secrets = request.secrets
        guard client != nil else {
            let why = live.update { $0.failure } ?? "not running"
            deliver(.endFileError("the video engine failed to start: \(why)"))
            return
        }
        // A resize cycle under way gives `video-aspect-override` back first:
        // the option outlives the file.
        setAspect(resize.reset())
        for (name, value) in request.properties { perform(.set(name, value)) }
        // `pause` is global: it survives `stop` and `loadfile` (desktop).
        perform(.set("pause", .flag(false)))
        send(["loadfile", request.url, "replace", "-1", request.start], label: "loadfile \(request.url)", isLoad: true, subtitles: request.subtitles)
    }

    func perform(_ op: Op) {
        switch op {
        case let .set(name, value):
            guard let client else { return }
            do {
                try client.setPropertyAsync(name, value, replyID: loop.register("set \(name)"))
            } catch {
                log.warning("set \(name, privacy: .public): \(self.loop.redact(error.message), privacy: .public)")
            }
        case .command(let args):
            send(args, label: args.first ?? "command")
        }
    }

    private func send(_ args: [String], label: String, isLoad: Bool = false, subtitles: [ExternalSubtitle] = []) {
        guard let client else { return }
        do {
            try client.commandAsync(args, replyID: loop.register(label, isLoad: isLoad, subtitles: subtitles))
        } catch {
            let message = loop.redact(error.message)
            log.warning("\(self.loop.redact(label), privacy: .public): \(message, privacy: .public)")
            if isLoad { deliver(.endFileError(message)) }
        }
    }

    /// Testing: a synchronous read on the queue (`MPVHandle` only).
    func read(_ name: String) -> MPVNode? {
        dispatchPrecondition(condition: .onQueue(queue))
        return (client as? MPVHandle)?.property(name)
    }

    func requestStats() {
        guard let client else {
            live.statsRequestsFailed(MPVStats.properties.count)
            return
        }
        var failed = 0
        for name in MPVStats.properties {
            do { try client.propertyAsync(name, replyID: MPVStats.replyID) } catch { failed += 1 }
        }
        if failed > 0 { live.statsRequestsFailed(failed) }
    }

    func stopFile() {
        loop.dropPendingSubtitles()
        setAspect(resize.reset())
        send(["stop"], label: "stop")
    }

    // MARK: Close

    /// `quit`, then the core's release here, off main (`MPVHandle.deinit`
    /// destroys it once), then the layer's release on main. Idempotent.
    func close() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !closed else { return }
        closed = true
        loop.dropPendingSubtitles()
        if let client { try? client.commandAsync(["quit"], replyID: 0) }
        client = nil
        live.update {
            $0.closed = true
            $0.loaded = false
            $0.statsPending = 0
        }
        if let layer {
            self.layer = nil
            DispatchQueue.main.async { withExtendedLifetime(layer) {} }
        }
        if !finished {
            finished = true
            continuation.yield(.shutdown)
            continuation.finish()
        }
    }
}

/// `decoder-list` against `Probes.softwareVideoCodecs` (the capability
/// report's software decoders, a property of the build).
enum MPVDecoders {
    /// A note when mpv lacks a decoder the report lists, `nil` when it has them all.
    static func note(decoderList: MPVNode, expected: [VideoCodec]) -> String? {
        guard let list = decoderList.asArray else {
            return "mpv's decoder-list could not be read; software decoders are assumed from the build."
        }
        let available = Set(list.compactMap { $0["codec"]?.asString }.map(VideoCodec.parse))
        let missing = expected.filter { !available.contains($0) }
        guard !missing.isEmpty else { return nil }
        return "mpv's decoder-list lacks \(missing.map(\.label).joined(separator: ", ")), which the capability report lists as software decoders."
    }
}

/// Tasks cancelled together (the app lifecycle observers), reachable from `deinit`.
private final class TaskBag: Sendable {
    private let tasks = Mutex<[Task<Void, Never>]>([])

    func add(_ task: Task<Void, Never>) {
        tasks.withLock { $0.append(task) }
    }

    func cancelAll() {
        let all = tasks.withLock { t in
            defer { t = [] }
            return t
        }
        for task in all { task.cancel() }
    }
}
