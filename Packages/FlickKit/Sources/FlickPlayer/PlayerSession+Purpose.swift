import FlickCore
import FlickPlayback

// Why a title plays (local, Picture in Picture, AirPlay) and moving it from
// one purpose to another at the same position (tasks 17 and 18).

/// The outcome of a start that may fall back (`switchPurpose(_:resumingFor:)`,
/// `play(…, resumingFor:)`).
public struct PurposeSwitch: Sendable {
    /// The decision now playing.
    public var decision: PlaybackDecision
    /// Why the title could not be decided for the purpose asked (an AirPlay
    /// receiver's stream the server will not give, a system player that
    /// already failed on it): it then plays for the fallback.
    public var failure: FlickError?
}

extension PlayerSession {
    /// Relaunches the current title at the same position, on the same tracks
    /// and in the same pause, for another purpose (Picture in Picture,
    /// AirPlay, back here), on a new engine when the decision asks for one.
    /// With a `fallback`, a title that cannot be decided for `purpose` starts
    /// for the fallback instead, and `failure` says why.
    @discardableResult
    public func switchPurpose(_ purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose?) async throws(FlickError) -> PurposeSwitch {
        guard let s = current, let request = resumeRequest(keepingPause: true) else { throw Self.nothingPlaying }
        return try await start(request, provider: s.provider, settings: s.requestedSettings, displayID: s.displayID, purpose: purpose, resumingFor: fallback, owner: s.owner, nativeFailure: s.nativeFailure)
    }

    /// `play`, falling back the same way (a title that starts for AirPlay).
    @discardableResult
    public func play(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose, owner: PlaybackOwner? = nil) async throws(FlickError) -> PurposeSwitch {
        try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, resumingFor: fallback, owner: owner, nativeFailure: nil)
    }

    /// The codes of a title that cannot be decided for a purpose; any other
    /// failure (the network, the server) is the title's, not the purpose's,
    /// and is not retried.
    static let undecidable: Set<String> = [FlickCode.playBlocked.id, FlickCode.plrNative.id]

    private func start(_ request: PlayRequest, provider: any PlaybackProvider, settings: Settings, displayID: String?, purpose: PlaybackPurpose, resumingFor fallback: PlaybackPurpose?, owner: PlaybackOwner?, nativeFailure: DecisionReason?) async throws(FlickError) -> PurposeSwitch {
        // `start` counts itself once, at once.
        let mine = generation + 1
        do {
            let decision = try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: purpose, owner: owner, nativeFailure: nativeFailure)
            return PurposeSwitch(decision: decision, failure: nil)
        } catch {
            // Stopped, or another title came first: nothing to resume.
            guard let fallback, fallback != purpose, generation == mine, Self.undecidable.contains(error.code) else { throw error }
            log.warning("could not start for \(String(describing: purpose), privacy: .public) (\(error.code, privacy: .public)); playing for \(String(describing: fallback), privacy: .public) instead")
            let decision = try await start(request, provider: provider, settings: settings, displayID: displayID, purpose: fallback, owner: owner, nativeFailure: nativeFailure)
            return PurposeSwitch(decision: decision, failure: error)
        }
    }
}
