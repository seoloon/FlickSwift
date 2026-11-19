import Foundation
import Libmpv
import FlickCore

/// The libmpv calls the engine makes once a core runs: asynchronous writes
/// and reads, plus the event side. `MPVHandle` is the real one; tests inject
/// a fake to check the threading rule.
protocol MPVClient: MPVEventSource {
    func setPropertyAsync(_ name: String, _ value: MPVNode, replyID: UInt64) throws(FlickError)
    func commandAsync(_ args: [String], replyID: UInt64) throws(FlickError)
    func propertyAsync(_ name: String, replyID: UInt64) throws(FlickError)
    /// `body` runs on an mpv thread whenever events are queued.
    func setWakeup(_ body: @escaping @Sendable () -> Void)
}

/// One mpv core. Port of `DESK/crates/mpv/src/handle.rs` (`Mpv` and `Events`
/// in one type), linked statically through MPVKit instead of loaded at
/// runtime (`sys.rs`).
///
/// ## Threads (R-T10-1)
/// libmpv's client API is thread-safe, but every **synchronous** call waits
/// for the playback core (`mp_dispatch_lock`), the core can wait for the vo
/// thread (`vo_reconfig` and `vo_control` use `mp_dispatch_run`), and the vo
/// thread waits for the main thread in `MPVMetalLayer`'s setters. So the
/// synchronous calls (`create`, `initialize`, `setProperty`, `property`,
/// `command`, `observe`, `requestLogMessages`, and the destroy in `deinit`)
/// run only **off the main thread**, on the engine's queue. The `…Async`
/// calls only enqueue a request and return; their results come back as
/// reply events. `nextEvent()` has a single caller (libmpv allows one waiter).
///
/// ## Lifetime
/// The pointer is destroyed once, in `deinit`, after the engine has sent
/// `quit`: the wakeup callback is cleared first (no callback is in flight
/// once `mpv_set_wakeup_callback` returns), then `mpv_terminate_destroy`,
/// then the callback's context is released. A failed `create` or
/// `initialize` destroys through the same `deinit`, never twice.
final class MPVHandle: MPVClient, @unchecked Sendable {
    private let mpv: OpaquePointer
    /// Options `create` skipped as "not found" (iOS and tvOS only; always
    /// empty on macOS, where a miss is an error).
    private(set) var skippedOptions: [String] = []
    /// The wakeup callback's context, retained until after the destroy.
    private var wakeup: Unmanaged<Wakeup>?

    private final class Wakeup {
        let body: @Sendable () -> Void
        init(_ body: @escaping @Sendable () -> Void) { self.body = body }
    }

    private init(_ mpv: OpaquePointer) {
        self.mpv = mpv
    }

    deinit {
        assert(!Thread.isMainThread, "mpv_terminate_destroy on the main thread can deadlock (see MPVMetalLayer)")
        mpv_set_wakeup_callback(mpv, nil, nil)
        mpv_terminate_destroy(mpv)
        wakeup?.release()
    }

    /// Options libmpv reports as "not found" on iOS and tvOS, whose MPVKit
    /// build has no Lua (spike: `osc`, `ytdl` and every `load-*`). They are
    /// set everywhere so the guarantee holds if Lua ever ships there.
    static func mayBeMissing(_ name: String) -> Bool {
        name == "osc" || name == "ytdl" || name.hasPrefix("load-")
    }

    /// Creates a core and sets its pre-init options in order. An option error
    /// is a failure, except, on iOS and tvOS only, "option not found" for
    /// `mayBeMissing` names. macOS has Lua, so these options exist there: a
    /// miss would mean MPVKit renamed a script option, and skipping the old
    /// name's `=no` would let the renamed script load (LuaJIT, a SIGKILLed
    /// sandboxed app). There it fails.
    static func create(options: [(String, String)]) throws(FlickError) -> MPVHandle {
        guard let raw = mpv_create() else {
            throw .playback(FlickCode.plrInit.tag("The video engine could not be created."))
        }
        let handle = MPVHandle(raw)
        for (name, value) in options {
            let rc = mpv_set_option_string(raw, name, value)
            #if os(iOS) || os(tvOS)
            if rc == MPV_ERROR_OPTION_NOT_FOUND.rawValue && mayBeMissing(name) {
                handle.skippedOptions.append(name)
                continue
            }
            #endif
            // The value stays out of the message: it can be a path or a user string.
            try check(rc, FlickCode.plrInit, "option \(name)")
        }
        return handle
    }

    func initialize() throws(FlickError) {
        try Self.check(mpv_initialize(mpv), FlickCode.plrInit, "initialize")
    }

    // MARK: Synchronous (off main only)

    func setProperty(_ name: String, _ value: MPVNode) throws(FlickError) {
        let rc = value.withCNode { mpv_set_property(mpv, name, MPV_FORMAT_NODE, $0) }
        try Self.check(rc, FlickCode.plrCommand, "set \(name)")
    }

    /// `nil` when the property is unavailable or unknown.
    func property(_ name: String) -> MPVNode? {
        var node = mpv_node()
        guard mpv_get_property(mpv, name, MPV_FORMAT_NODE, &node) >= 0 else { return nil }
        defer { mpv_free_node_contents(&node) }
        return MPVNode(node)
    }

    func command(_ args: [String]) throws(FlickError) {
        let rc = Self.withArgv(args) { mpv_command(mpv, $0) }
        try Self.check(rc, FlickCode.plrCommand, "command \(args.first ?? "")")
    }

    /// Observes `name` as a node; changes arrive as `propertyChange` events.
    func observe(_ name: String) throws(FlickError) {
        try Self.check(mpv_observe_property(mpv, 0, name, MPV_FORMAT_NODE), FlickCode.plrInit, "observe \(name)")
    }

    func requestLogMessages(_ level: String) throws(FlickError) {
        try Self.check(mpv_request_log_messages(mpv, level), FlickCode.plrInit, "request_log_messages \(level)")
    }

    // MARK: Asynchronous (enqueue only)

    func setPropertyAsync(_ name: String, _ value: MPVNode, replyID: UInt64) throws(FlickError) {
        let rc = value.withCNode { mpv_set_property_async(mpv, replyID, name, MPV_FORMAT_NODE, $0) }
        try Self.check(rc, FlickCode.plrCommand, "set \(name)")
    }

    func commandAsync(_ args: [String], replyID: UInt64) throws(FlickError) {
        let rc = Self.withArgv(args) { mpv_command_async(mpv, replyID, $0) }
        try Self.check(rc, FlickCode.plrCommand, "command \(args.first ?? "")")
    }

    func propertyAsync(_ name: String, replyID: UInt64) throws(FlickError) {
        try Self.check(mpv_get_property_async(mpv, replyID, name, MPV_FORMAT_NODE), FlickCode.plrCommand, "get \(name)")
    }

    // MARK: Events

    /// Called from the engine's (nonisolated) queue: the C callback literal
    /// below must not inherit the main actor's isolation, or it traps when
    /// mpv calls it from its own thread (spike).
    func setWakeup(_ body: @escaping @Sendable () -> Void) {
        let context = Unmanaged.passRetained(Wakeup(body))
        mpv_set_wakeup_callback(mpv, { pointer in
            guard let pointer else { return }
            Unmanaged<Wakeup>.fromOpaque(pointer).takeUnretainedValue().body()
        }, context.toOpaque())
        wakeup?.release()
        wakeup = context
    }

    /// The next queued event without waiting (`mpv_wait_event(0)`), decoded.
    /// A `video-reconfig` carries the stream's `video-params/gamma`, read
    /// here (synchronously: this runs on the engine's queue).
    func nextEvent() -> MPVRawEvent? {
        guard let event = mpv_wait_event(mpv, 0)?.pointee else { return nil }
        let reply = event.reply_userdata
        let error = event.error < 0 ? String(cString: mpv_error_string(event.error)) : nil
        switch event.event_id {
        case MPV_EVENT_NONE:
            return nil
        case MPV_EVENT_SHUTDOWN:
            return .shutdown
        case MPV_EVENT_LOG_MESSAGE:
            guard let m = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee else { return .other("log-message") }
            return .log(prefix: Self.text(m.prefix), level: Self.text(m.level), text: Self.text(m.text))
        case MPV_EVENT_START_FILE:
            let entry = event.data?.assumingMemoryBound(to: mpv_event_start_file.self).pointee.playlist_entry_id
            return .startFile(entryID: entry.map { Int($0) })
        case MPV_EVENT_FILE_LOADED:
            return .fileLoaded
        case MPV_EVENT_END_FILE:
            guard let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee else { return .endFile(reason: .unknown, error: nil) }
            let reason: MPVEndReason = switch end.reason {
            case MPV_END_FILE_REASON_EOF: .eof
            case MPV_END_FILE_REASON_STOP: .stop
            case MPV_END_FILE_REASON_QUIT: .quit
            case MPV_END_FILE_REASON_ERROR: .error
            case MPV_END_FILE_REASON_REDIRECT: .redirect
            default: .unknown
            }
            return .endFile(reason: reason, error: end.error < 0 ? String(cString: mpv_error_string(end.error)) : nil)
        case MPV_EVENT_VIDEO_RECONFIG:
            return .videoReconfig(gamma: property("video-params/gamma")?.asString, shape: MPVResizeSync.Shape(videoOutParams: property("video-out-params")))
        case MPV_EVENT_AUDIO_RECONFIG:
            return .audioReconfig
        case MPV_EVENT_PLAYBACK_RESTART:
            return .playbackRestart
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let p = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee else { return .other("property-change") }
            return .propertyChange(name: Self.text(p.name), value: Self.value(p))
        case MPV_EVENT_GET_PROPERTY_REPLY:
            guard let p = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee else { return .other("get-property-reply") }
            return .getPropertyReply(id: reply, name: Self.text(p.name), value: error == nil ? Self.value(p) : nil, error: error)
        case MPV_EVENT_SET_PROPERTY_REPLY:
            return .setPropertyReply(id: reply, error: error)
        case MPV_EVENT_COMMAND_REPLY:
            // `loadfile` answers with its `playlist_entry_id`.
            let result = event.data?.assumingMemoryBound(to: mpv_event_command.self).pointee.result
            return .commandReply(id: reply, error: error, result: error == nil ? result.map(MPVNode.init) ?? .none : .none)
        default:
            return .other(String(cString: mpv_event_name(event.event_id)))
        }
    }

    // MARK: Helpers

    private static func value(_ p: mpv_event_property) -> MPVNode {
        guard p.format == MPV_FORMAT_NODE, let data = p.data else { return .none }
        return MPVNode(data.assumingMemoryBound(to: mpv_node.self).pointee)
    }

    private static func text(_ p: UnsafePointer<CChar>?) -> String {
        p.map { String(cString: $0) } ?? ""
    }

    private static func withArgv(_ args: [String], _ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>) -> CInt) -> CInt {
        var argv: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        argv.append(nil)
        defer { for p in argv { free(UnsafeMutablePointer(mutating: p)) } }
        return argv.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
    }

    private static func check(_ rc: CInt, _ code: Code, _ what: String) throws(FlickError) {
        guard rc < 0 else { return }
        throw .playback(code.tag("The video engine refused \(what) (\(String(cString: mpv_error_string(rc))))."))
    }
}
