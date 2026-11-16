import Foundation
import QuartzCore
import FlickCore
@testable import FlickPlayer

/// A scriptable `PlayerEngine`: records what the session asks of it and
/// emits the events a test gives it, in order, on its single-consumer stream.
@MainActor
final class FakeEngine: PlayerEngine {
    let kind: EngineKind
    let events: AsyncStream<EngineEvent>
    let videoLayer = CALayer()
    var pictureInPicture: PictureInPictureSource? { nil }
    var appliedOptions: [AppliedOption] = []

    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let order: OrderLog?

    private(set) var loads: [EngineLoad] = []
    private(set) var commands: [PlayerCommand] = []
    private(set) var applies: [(settings: Settings, playing: AudioOutputPlan?, pip: Bool)] = []
    private(set) var videoCorrections: [VideoOutputPlan] = []
    private(set) var pcmFallbacks: [Bool] = []
    private(set) var stops = 0
    private(set) var shutdowns = 0
    /// Events accepted by the stream (the session will see each one).
    private(set) var emitted = 0
    var loadError: FlickError?
    /// A late engine: its stream stays open after `shutdown`, so what it
    /// emits then still reaches the session (which must ignore it).
    var keepsStreamOpen = false
    var timing: LiveTiming?
    var measured = LiveStats()

    init(kind: EngineKind, order: OrderLog? = nil) {
        self.kind = kind
        self.order = order
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
    }

    func emit(_ events: EngineEvent...) {
        for event in events {
            if case .enqueued = continuation.yield(event) { emitted += 1 }
        }
    }

    var subtitleSelections: [Int?] {
        commands.compactMap { if case let .selectTrack(.sub, id) = $0 { .some(id) } else { nil } }
    }

    func selections(_ kind: TrackType) -> [Int?] {
        commands.compactMap { if case let .selectTrack(k, id) = $0, k == kind { .some(id) } else { nil } }
    }

    // MARK: PlayerEngine

    func load(_ load: EngineLoad) throws(FlickError) {
        if let loadError { throw loadError }
        order?.append("load \(kind.rawValue)")
        loads.append(load)
    }

    func send(_ command: PlayerCommand) throws(FlickError) {
        if case .stop = command {
            stop()
            return
        }
        commands.append(command)
    }

    func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool) {
        applies.append((settings, playing, pip))
    }

    func correctVideoOutput(_ plan: VideoOutputPlan, display: DisplayCapabilities?) {
        videoCorrections.append(plan)
    }

    func fallBackToPCM(exclusive: Bool) {
        pcmFallbacks.append(exclusive)
    }

    func stats() -> LiveStats { measured }
    func liveTiming() -> LiveTiming? { timing }

    func stop() {
        order?.append("stop \(kind.rawValue)")
        stops += 1
    }

    func shutdown() {
        shutdowns += 1
        emit(.shutdown)
        if !keepsStreamOpen { continuation.finish() }
    }
}

/// Hands out `FakeEngine`s and remembers them.
@MainActor
final class FakeEngineFactory: EngineFactory {
    private(set) var made: [FakeEngine] = []
    let order: OrderLog?

    init(order: OrderLog? = nil) {
        self.order = order
    }

    func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine {
        let engine = FakeEngine(kind: kind, order: order)
        made.append(engine)
        return engine
    }

    /// Every event accepted by any engine made so far.
    var emitted: Int { made.reduce(0) { $0 + $1.emitted } }
    var last: FakeEngine? { made.last }
}

/// The order of side effects across fakes (audio session, loads).
final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func append(_ entry: String) { lock.withLock { entries.append(entry) } }
    var all: [String] { lock.withLock { entries } }
}

/// Records activations instead of touching `AVAudioSession`.
final class FakeAudioSession: PlaybackAudioSession {
    let order: OrderLog
    init(order: OrderLog) { self.order = order }
    func activate() async { order.append("audio on") }
    func deactivate() async { order.append("audio off") }
}

/// Records what the session puts on the window.
@MainActor
final class FakeDisplayCriteria: DisplayCriteriaTarget {
    private(set) var set: [NativeDisplayCriteria.Spec?] = []
    func setDisplayCriteria(_ spec: NativeDisplayCriteria.Spec?) { set.append(spec) }
}

/// A clock the test moves by hand. The session only reads `now`.
final class ManualClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)

    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .zero }

    func advance(by duration: Duration) {
        lock.withLock { current = current.advanced(by: duration) }
    }

    /// The session never sleeps on its clock; a sleep that would wait fails.
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        if deadline > now { throw CancellationError() }
    }
}
