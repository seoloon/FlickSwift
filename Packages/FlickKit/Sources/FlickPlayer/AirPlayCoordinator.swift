import Foundation
import Observation
import os
import FlickCore
import FlickNet
import FlickPlayback

// AirPlay (task 18). The desktop casts with its own AirPlay stack
// (`cast_*` commands, `CastPanel`): it finds the receivers, pairs with them
// and sends them the stream. Here the system does all of it: the route
// picker (`RoutePickerButton`) chooses the receiver, and the system player
// (AVPlayer, `allowsExternalPlayback`) hands its video to it. A title mpv
// plays is relaunched on the system player at the same position and on the
// same tracks (`PlayerSession.switchPurpose(.airPlay)`, D4), opening the
// tokenized URL (D6); a file the receiver cannot open is asked of the
// server as HLS, and the decision says so (`airplay-server-hls`, D7).

/// An AirPlay receiver the system sends to.
public struct AirPlayRoute: Hashable, Sendable {
    /// Its name as the system gives it; `nil` where it gives none (macOS).
    public var name: String?

    public init(name: String?) {
        self.name = name
    }
}

/// Where the system sends the picture and the sound: the AirPlay route
/// (`SystemAirPlayRoutes`; a simulated one in tests).
@MainActor
public protocol AirPlayRouteSource: AnyObject {
    /// The AirPlay receiver chosen now; `nil` while this device plays.
    var route: AirPlayRoute? { get }
    /// The system player's video is on the receiver
    /// (`AVPlayer.isExternalPlaybackActive` of the engine `watch`ed). An
    /// AirPlay speaker takes the sound only: this stays false.
    var videoOnReceiver: Bool { get }
    /// `route` or `videoOnReceiver` changed.
    var onChange: (@MainActor () -> Void)? { get set }
    /// The engine playing now, whose player `videoOnReceiver` follows.
    func watch(_ engine: (any PlayerEngine)?)
}

/// Follows the AirPlay route for the player that owns the session (D8).
///
/// - A receiver chosen: the title is relaunched for `.airPlay` at the same
///   position and on the same tracks (`switchPurpose`).
/// - The route back to this device: relaunched for `.local` where it was
///   (D4 picks the engine again: mpv, often).
/// - The receiver fails, or the title cannot be sent to it: `onFailure`
///   (FLK-CAST-005) and the title plays here again at the same position. It
///   does not go back to that receiver until the route changes.
/// - A receiver that never takes the video (an AirPlay speaker) within
///   `confirmWithin` of the title playing: back here, the sound staying on
///   the speaker (the system's route), never asking the server for a
///   stream for it again while that route stays.
///
/// One relaunch at a time: a route that changes during one is followed
/// once it is done. A preroll (a silent request) is left where it is.
/// Only a player that owns the session follows it: one another window
/// displaced is `close`d, and `follow`s again when it plays once more.
@MainActor @Observable
public final class AirPlayCoordinator {
    /// The receiver showing the video now: the player says "Casting to …".
    public private(set) var casting: AirPlayRoute?
    /// A relaunch to or from the receiver is under way.
    public private(set) var isSwitching = false
    /// This player follows the route (see `close` / `follow`).
    public private(set) var following = false
    /// The receiver failed, or the title could not be sent to it (the
    /// title plays here again).
    @ObservationIgnored public var onFailure: @MainActor (FlickError) -> Void = { _ in }
    /// The player owns the session (D8): only then does it act on it.
    @ObservationIgnored public var isOwner: @MainActor () -> Bool = { true }

    /// How long a title on the receiver waits for its video to be taken.
    public static let confirmWithin = Duration.seconds(8)

    @ObservationIgnored let session: PlayerSession
    @ObservationIgnored let routes: any AirPlayRouteSource
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "airplay")
    /// The route last seen: `refused` and `audioOnly` last until it changes.
    @ObservationIgnored private var seen: AirPlayRoute?
    /// The receiver failed on this route: the title stays here.
    @ObservationIgnored private var refused = false
    /// The receiver never took the video on this route: the title stays here.
    @ObservationIgnored private var audioOnly = false
    @ObservationIgnored private var switching: Task<Void, Never>?
    /// The route or the session changed during a relaunch: look again after it.
    @ObservationIgnored private var again = false
    @ObservationIgnored private var confirming: Task<Void, Never>?
    @ObservationIgnored private var watches: [Task<Void, Never>] = []
    /// The session's state last looked at (positions do not count).
    @ObservationIgnored private var lastState: SessionState?

    /// `sleep`: the wait of `confirmWithin` (a hand-driven one in tests).
    public init(
        session: PlayerSession,
        routes: any AirPlayRouteSource,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.session = session
        self.routes = routes
        self.sleep = sleep
        follow()
    }

    /// The purpose a new title starts with in this player: `.airPlay` while
    /// a receiver is chosen that has not failed (nor kept only the sound),
    /// else `fallback`. Never for a preroll.
    public func purpose(else fallback: PlaybackPurpose, silent: Bool = false) -> PlaybackPurpose {
        guard following, !silent, let route = routes.route else { return fallback }
        note(route)
        return refused || audioOnly ? fallback : .airPlay
    }

    /// A title could not be sent to the receiver and plays here instead
    /// (`PlayerSession.play(…, resumingFor:)`): said, and that receiver is
    /// not tried again until the route changes.
    public func receiverRefused(_ error: FlickError) {
        refused = true
        let failure = Self.failed(routes.route, error.message)
        log.error("\(Redact.tokens(failure.message), privacy: .public)")
        onFailure(failure)
    }

    /// Follows the route and the session. Once until `close`; again after it.
    public func follow() {
        guard !following else { return }
        following = true
        routes.onChange = { [weak self] in self?.reconcile() }
        let session = self.session
        watches = [
            Task { [weak self] in
                for await _ in Observations({ @MainActor in session.engine.map(ObjectIdentifier.init) }) {
                    guard let self else { return }
                    self.routes.watch(session.engine)
                    self.reconcile()
                }
            },
            Task { [weak self] in
                for await state in Observations({ @MainActor in SessionState(session) }) {
                    guard let self else { return }
                    guard state != self.lastState else { continue }
                    self.lastState = state
                    self.reconcile()
                }
            },
        ]
        reconcile()
    }

    /// The player is gone, or another window took the session (D8): the
    /// route is no longer followed. A relaunch under way finishes.
    public func close() {
        following = false
        routes.onChange = nil
        for task in watches { task.cancel() }
        watches = []
        lastState = nil
        stopConfirming()
        casting = nil
    }

    // MARK: Following

    /// What the session shows of itself, without the position.
    private struct SessionState: Equatable {
        var item: ItemRef?
        var phase: Phase
        var decision: PlaybackDecision?
        var error: String?

        @MainActor init(_ session: PlayerSession) {
            let s = session.snapshot
            (item, phase, decision, error) = (s.item, s.phase, s.decision, s.error)
        }
    }

    /// A new route forgets what the last one did.
    private func note(_ route: AirPlayRoute?) {
        guard route != seen else { return }
        seen = route
        refused = false
        audioOnly = false
    }

    /// Brings the title where the route says, one relaunch at a time.
    private func reconcile() {
        let route = routes.route
        note(route)
        updateCasting()
        guard following, isOwner() else { return }
        guard switching == nil else {
            again = true
            return
        }
        guard let s = session.current, !s.request.silent else { return stopConfirming() }
        let onReceiver = s.purpose == .airPlay
        let failed = session.snapshot.phase == .error && session.snapshot.item == s.request.item

        if onReceiver && failed {
            // The receiver gave up: here again, where it was.
            refused = route != nil
            let failure = Self.failed(route, Self.receiverMessage)
            log.error("\(Redact.tokens(failure.message), privacy: .public) (\(Redact.tokens(self.session.snapshot.error ?? ""), privacy: .public))")
            onFailure(failure)
            return relaunch(.local)
        }
        if onReceiver && (route == nil || refused || audioOnly) {
            return relaunch(.local)
        }
        if !onReceiver && route != nil && !refused && !audioOnly && !failed {
            return relaunch(.airPlay)
        }
        confirmVideo(s)
    }

    private func relaunch(_ purpose: PlaybackPurpose) {
        stopConfirming()
        isSwitching = true
        let route = routes.route
        switching = Task { [weak self] in
            guard let self else { return }
            await self.perform(purpose, route: route)
            self.switching = nil
            self.isSwitching = false
            self.again = false
            self.reconcile()
        }
    }

    private func perform(_ purpose: PlaybackPurpose, route: AirPlayRoute?) async {
        do {
            switch purpose {
            case .airPlay:
                log.info("AirPlay route \(route?.name ?? "-", privacy: .public): relaunching on the system player for the receiver")
                let outcome = try await session.switchPurpose(.airPlay, resumingFor: .local)
                // Sent elsewhere meanwhile: whatever failed was that route's.
                if let failure = outcome.failure, routes.route == route { receiverRefused(failure) }
            case .local, .pictureInPicture:
                log.info("AirPlay ended: playing here again")
                try await session.switchPurpose(.local)
            }
        } catch {
            // Stopped, or another title came first: nothing to bring back.
            log.notice("AirPlay relaunch not done: \(Redact.tokens(error.message), privacy: .public)")
        }
    }

    private func updateCasting() {
        let onReceiver = following && isOwner() && session.current?.purpose == .airPlay
            && session.engine?.kind == .native && routes.videoOnReceiver
        let now = onReceiver ? routes.route ?? AirPlayRoute(name: nil) : nil
        if now != casting { casting = now }
    }

    // MARK: A receiver that keeps only the sound

    /// The title plays for the receiver but its video is not there: after
    /// `confirmWithin`, the route is taken for an AirPlay speaker.
    private func confirmVideo(_ s: Current) {
        guard s.purpose == .airPlay, session.snapshot.phase == .playing, !routes.videoOnReceiver else {
            if routes.videoOnReceiver || s.purpose != .airPlay { stopConfirming() }
            return
        }
        guard confirming == nil else { return }
        let sleep = self.sleep
        confirming = Task { [weak self] in
            // Cancelled once the video is there or the title moved: nothing.
            guard (try? await sleep(Self.confirmWithin)) != nil, !Task.isCancelled, let self else { return }
            self.confirming = nil
            guard self.session.current?.purpose == .airPlay, !self.routes.videoOnReceiver else { return }
            self.log.notice("the AirPlay receiver took no video in \(String(describing: Self.confirmWithin), privacy: .public): playing the picture here")
            self.audioOnly = true
            self.reconcile()
        }
    }

    private func stopConfirming() {
        confirming?.cancel()
        confirming = nil
    }

    // MARK: Errors

    static let receiverMessage = "The AirPlay device refused or could not play the stream."

    /// FLK-CAST-005, naming the receiver when the system gives its name
    /// (the desktop's "Could not cast to {name}").
    static func failed(_ route: AirPlayRoute?, _ why: String) -> FlickError {
        let target = route?.name ?? "the AirPlay device"
        return .playback(FlickCode.castAirPlay.tag("Could not cast to \(target). \(why) Playing here again."))
    }

    // MARK: Testing

    /// Returns once no relaunch is under way.
    func idle() async {
        while let task = switching { await task.value }
    }
}

// MARK: - The session side

/// The outcome of a start that falls back (`PlayerSession.play(…, resumingFor:)`).
public struct PurposeSwitch: Sendable {
    /// The decision now playing.
    public var decision: PlaybackDecision
    /// Why the title could not start for the purpose asked: it then plays
    /// for the fallback.
    public var failure: FlickError?
}

extension PlayerSession {
    /// Why the current title plays (`nil`: nothing does).
    public var purpose: PlaybackPurpose? { current?.purpose }

    /// `switchPurpose`, and when the title cannot start for `purpose` (an
    /// AirPlay receiver's stream the server will not give), it starts again
    /// for `fallback` at the same position and on the same tracks.
    @discardableResult
    public func switchPurpose(_ purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose) async throws(FlickError) -> PurposeSwitch {
        guard let s = current, let request = resumeRequest() else { throw Self.nothingPlaying }
        return try await start(request, provider: s.provider, settings: s.requestedSettings, displayID: s.displayID, purpose: purpose, resumingFor: fallback, nativeFailure: s.nativeFailure)
    }

    /// `play`, falling back the same way (a title that starts for AirPlay).
    @discardableResult
    public func play(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose) async throws(FlickError) -> PurposeSwitch {
        try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, resumingFor: fallback, nativeFailure: nil)
    }

    private func start(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose, nativeFailure: DecisionReason?) async throws(FlickError) -> PurposeSwitch {
        // `start` counts itself once, at once.
        let mine = generation + 1
        do {
            let decision = try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, nativeFailure: nativeFailure)
            return PurposeSwitch(decision: decision, failure: nil)
        } catch {
            // Stopped, or another title came first: nothing to resume.
            guard generation == mine else { throw error }
            log.warning("could not start for \(String(describing: purpose), privacy: .public); playing for \(String(describing: fallback), privacy: .public) instead")
            let decision = try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: fallback, nativeFailure: nativeFailure)
            return PurposeSwitch(decision: decision, failure: error)
        }
    }
}
