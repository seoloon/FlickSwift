import Foundation
import CoreGraphics
import MediaPlayer
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import FlickCore
import FlickPlayer

// Media keys, the lock screen, Control Center and the system's Now Playing
// (task 21a). The desktop's keys (`DESK/ui/src/nav/input.ts` KEYS):
// `MediaPlayPause` → play / pause, `MediaFastForward` / `MediaRewind` →
// ±10 s. Here the system gathers them: the keyboard's media keys (Mac, iPad
// hardware keyboard), headphones, the lock screen, Control Center, the
// Siri Remote app all arrive through `MPRemoteCommandCenter`, and what it
// shows comes from `MPNowPlayingInfoCenter`. There is no separate key path
// (`PlayerKey` has no seek case for them).
//
// AVPlayerEngine draws on an `AVPlayerLayer`, not an
// `AVPlayerViewController`: nothing publishes Now Playing for the app (no
// `updatesNowPlayingInfoCenter`, no `MPNowPlayingSession` with
// `automaticallyPublishesNowPlayingInfo`; the system player never writes
// `MPNowPlayingInfoCenter.default()` on its own), so this is the one
// publisher, whatever the engine. The system's own handling of an AVPlayer
// with no command targets (iOS) is superseded by the targets added here.

/// A command of the system's media controls, with what it carries.
enum RemoteCommand: Hashable, Sendable {
    case play
    case pause
    case togglePlayPause
    case skipForward(seconds: Double)
    case skipBackward(seconds: Double)
    /// The lock screen's scrubber: the position to go to.
    case changePlaybackPosition(seconds: Double)
    case nextTrack
    case previousTrack

    var kind: RemoteCommandKind {
        switch self {
        case .play: .play
        case .pause: .pause
        case .togglePlayPause: .togglePlayPause
        case .skipForward: .skipForward
        case .skipBackward: .skipBackward
        case .changePlaybackPosition: .changePlaybackPosition
        case .nextTrack: .nextTrack
        case .previousTrack: .previousTrack
        }
    }
}

/// The system's media commands the player answers.
enum RemoteCommandKind: Hashable, Sendable, CaseIterable {
    case play, pause, togglePlayPause, skipForward, skipBackward, changePlaybackPosition, nextTrack, previousTrack
}

/// What a command did (`MPRemoteCommandHandlerStatus`).
enum RemoteCommandStatus: Hashable, Sendable {
    case success
    /// There is a title, but this command cannot act on it now.
    case commandFailed
    /// Nothing this player can act on (another window's title, nothing loaded).
    case noActionableNowPlayingItem
}

typealias RemoteCommandHandler = @MainActor @Sendable (RemoteCommand) -> RemoteCommandStatus

/// What the lock screen, Control Center and the Now Playing widget show.
/// The system moves the position itself from `elapsedMs` and `rate`.
struct NowPlayingInfo: Equatable {
    /// The series for an episode, else the title (the player's title line).
    var title: String
    /// "S1 E2 · Title" for an episode, else the year (the player's second line).
    var subtitle: String?
    var durationMs: Int?
    var elapsedMs: Int
    /// 1 while playing; 0 paused, buffering or loading.
    var rate: Double
    var artwork: CGImage?

    /// The same but for the position.
    func sameApartFromElapsed(_ other: NowPlayingInfo) -> Bool {
        var a = self, b = other
        a.elapsedMs = 0
        b.elapsedMs = 0
        return a == b
    }
}

/// The system's command center and info sink (`SystemNowPlaying`; a fake in tests).
@MainActor
protocol NowPlayingSystem: AnyObject {
    /// The one handler of every command; `nil` removes the targets.
    func setHandler(_ handler: RemoteCommandHandler?)
    /// The commands offered; the others are disabled.
    func setEnabled(_ commands: Set<RemoteCommandKind>)
    /// What is shown; `nil` clears it.
    func setInfo(_ info: NowPlayingInfo?)
}

// MARK: - The app's one Now Playing

/// The system has one Now Playing per app, every window shares it: it
/// belongs to one player at a time. A player that claims it takes the
/// commands from the last one; one that no longer holds it (another window
/// took the session, D8) can neither change it nor clear it.
@MainActor
final class NowPlayingCenter {
    static let shared = NowPlayingCenter(system: SystemNowPlaying())

    let system: any NowPlayingSystem
    private weak var owner: AnyObject?
    private var enabled: Set<RemoteCommandKind> = []
    private var info: NowPlayingInfo?

    init(system: any NowPlayingSystem) {
        self.system = system
    }

    func holds(_ candidate: AnyObject) -> Bool { owner === candidate }

    /// `claimant` answers the commands from now on.
    func claim(_ claimant: AnyObject, handler: @escaping RemoteCommandHandler) {
        owner = claimant
        system.setHandler(handler)
    }

    /// What `by` offers and shows; ignored unless it holds the center.
    func update(_ by: AnyObject, commands: Set<RemoteCommandKind>, info: NowPlayingInfo) {
        guard holds(by) else { return }
        if commands != enabled {
            enabled = commands
            system.setEnabled(commands)
        }
        if info != self.info {
            self.info = info
            system.setInfo(info)
        }
    }

    /// `by` lets go: no command, nothing shown. Ignored unless it holds the center.
    func release(_ by: AnyObject) {
        guard holds(by) else { return }
        owner = nil
        system.setHandler(nil)
        enabled = []
        system.setEnabled([])
        info = nil
        system.setInfo(nil)
    }
}

// MARK: - A player's Now Playing

/// The Now Playing of one player (`PlayerModel`): it publishes the title and
/// answers the system's commands while this player owns the session (D8).
///
/// - Play, pause, play / pause → the title's pause; skip forward / back
///   (`preferredIntervals = [10]`) → ±10 s; the lock screen's scrubber → a
///   seek there; next / previous track (the Mac's F9 / F7) → the
///   neighbouring episode when there is one, else ±10 s, the desktop's
///   `MediaFastForward` / `MediaRewind` step (R-T21a-2). During a preroll:
///   play / pause only.
/// - Offered by phase (`commands`): the title's commands while it plays,
///   is paused or buffers; while it loads, or after it ended or failed,
///   only next / previous to a neighbouring episode.
/// - One press, one toggle (R-T21a-1): on tvOS a Siri Remote press reaches
///   the player (`PlayerKey.playPause`) and may reach the command center
///   too. A command-center play / pause within `samePressWithin` of the
///   in-app one is dropped, and the other way round (`inAppPlayPause`).
/// - A command it cannot act on says so: `.noActionableNowPlayingItem` for
///   another window's title or nothing playing, `.commandFailed` for a title
///   that is loading or a command it does not offer now.
/// - Published when what is shown changes (title, duration, playing or
///   not, the commands offered) and when the position leaves the one the
///   system extrapolates by more than `driftMs` (a seek, here or from the
///   lock screen); never for the position reports themselves.
/// - Artwork: the player's own placeholder picture (backdrop, else thumb,
///   else poster) at the size the player already fetched (`.hero`, so the
///   bytes are a cache hit), decoded small.
///
/// Without a center (the default of `PlayerModel`: tests, previews) it
/// publishes nothing and answers nothing; the app's player screen passes
/// the system's (`NowPlayingCenter.shared`).
///
/// Nothing happens before `follow()` (the player's `start`). A player
/// another window displaced, or one that closes, is `close`d: its targets
/// and info go, unless another player holds them already. It `follow`s
/// again when it plays once more.
@MainActor
final class NowPlaying {
    /// The skip interval, the desktop's ±10 s (`PlaybackFlow.seekStepMs`).
    static let skipSeconds = Double(PlaybackFlow.seekStepMs) / 1000
    /// The position may leave the system's extrapolation by this much (the
    /// engine reports every 250 ms, the player's position is whole seconds)
    /// before it is published again.
    static let driftMs = 2000
    /// The artwork's longest side once decoded: the lock screen's is small.
    nonisolated static let artworkPixels = 720
    /// A play / pause from the command center and one from the player this
    /// close together are one press (R-T21a-1).
    static let samePressWithin = Duration.milliseconds(300)

    /// This player follows its model (see `follow` / `close`).
    private(set) var following = false
    /// The player; set once by it.
    weak var model: PlayerModel?

    /// The app's Now Playing; `nil`: none.
    let center: NowPlayingCenter?
    private let now: () -> Duration
    private let loadArtwork: @Sendable (ImageRef) async -> CGImage?
    private var watch: Task<Void, Never>?
    /// This player claimed the center and keeps it until it is displaced or
    /// closed (an episode switch keeps it).
    private var claimed = false
    private var published: Published?
    /// The last title shown: kept while the next one's details load.
    private var shownItem: MediaItem?
    private var artworkFor: ItemRef?
    private var artwork: CGImage?
    private var artworkTask: Task<Void, Never>?
    /// When the player last acted on its own play / pause key, and when the
    /// command center last did, on the player's clock (R-T21a-1).
    private var lastInAppPlayPause: Duration?
    private var lastRemotePlayPause: Duration?

    private struct Published {
        var info: NowPlayingInfo
        var commands: Set<RemoteCommandKind>
        var at: Duration

        /// Where the system shows the position at `now`.
        func expectedMs(at now: Duration) -> Int {
            let (seconds, attoseconds) = (now - at).components
            let elapsed = Double(seconds) * 1000 + Double(attoseconds) / 1e15
            return info.elapsedMs + Int(elapsed * info.rate)
        }
    }

    /// `center`: the app's Now Playing (`nil`: none). `now`: the player's
    /// clock. `artwork`: decodes a picture of the title (`nil`: none).
    init(center: NowPlayingCenter?, now: @escaping () -> Duration, artwork: @escaping @Sendable (ImageRef) async -> CGImage?) {
        self.center = center
        self.now = now
        self.loadArtwork = artwork
    }

    /// Follows the player. Once until `close`; again after it.
    func follow() {
        guard watch == nil else { return }
        following = true
        watch = Task { [weak self] in
            var last: Watched?
            for await watched in Observations({ @MainActor [weak self] in self?.watched() }) {
                guard let self, self.following else { return }
                // Every snapshot change wakes it (`ownsSession` reads the
                // session): only a change of what it watches counts.
                if let watched, watched == last { continue }
                last = watched
                self.refresh()
            }
        }
        refresh()
    }

    /// The player is gone, or another window took the session (D8): its
    /// commands and info go, unless another player holds them already.
    func close() {
        following = false
        watch?.cancel()
        watch = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkFor = nil
        artwork = nil
        shownItem = nil
        letGo()
        // Whether it was claimed or not: only the holder's release counts.
        center?.release(self)
    }

    // MARK: Following the player

    /// What the player shows that Now Playing depends on (read for the
    /// observation; `refresh` reads it again). The whole-second position, not
    /// the timeline: a jump still wakes it, a position report does not.
    private struct Watched: Equatable, Sendable {
        var owns: Bool
        var item: ItemRef?
        var title: String?
        var phase: Phase
        var durationMs: Int?
        var positionMs: Int
        var preroll: Bool
        var next: Bool
        var previous: Bool
    }

    private func watched() -> Watched? {
        guard let model else { return nil }
        return Watched(
            owns: model.ownsSession && !model.displaced && !model.closed,
            item: model.item?.id, title: model.item?.title, phase: model.phase,
            durationMs: model.durationMs, positionMs: model.positionMs,
            preroll: model.intent.preroll != nil, next: model.next != nil, previous: model.previous != nil
        )
    }

    private func refresh() {
        guard following, let model, let center else { return }
        guard !model.displaced, !model.closed else { return letGo() }
        if !claimed {
            // Claimed once the session plays this player's title.
            guard model.ownsSession else { return }
            claimed = true
            published = nil
            center.claim(self) { [weak self] command in
                self?.perform(command) ?? .noActionableNowPlayingItem
            }
        }
        if let item = model.item { shownItem = item }
        followArtwork(shownItem)
        let at = now()
        let info = info(model)
        let commands = Self.commands(model)
        if let published, published.commands == commands, published.info.sameApartFromElapsed(info),
           abs(published.expectedMs(at: at) - info.elapsedMs) <= Self.driftMs {
            return
        }
        published = Published(info: info, commands: commands, at: at)
        center.update(self, commands: commands, info: info)
    }

    private func letGo() {
        guard claimed else { return }
        claimed = false
        published = nil
        center?.release(self)
    }

    private func info(_ model: PlayerModel) -> NowPlayingInfo {
        let item = shownItem
        return NowPlayingInfo(
            title: item.map { $0.episode.flatMap(\.seriesTitle) ?? $0.title } ?? "",
            subtitle: item.flatMap(PlayerBottomBar.subtitle),
            durationMs: model.durationMs.flatMap { $0 > 0 ? $0 : nil },
            elapsedMs: model.shownPositionMs(),
            rate: model.phase == .playing ? 1 : 0,
            artwork: artwork
        )
    }

    /// What a command will do now (M3). While the title plays, is paused
    /// or buffers: play / pause; and, but for a preroll, the skips, next /
    /// previous (an episode, else ±10 s) and the scrubber once the duration
    /// is known. In any other phase: only next / previous to a neighbouring
    /// episode, never during a preroll.
    private static func commands(_ model: PlayerModel) -> Set<RemoteCommandKind> {
        let live = Self.live(model.phase)
        var commands: Set<RemoteCommandKind> = live ? [.play, .pause, .togglePlayPause] : []
        guard model.intent.preroll == nil else { return commands }
        if live {
            commands.formUnion([.skipForward, .skipBackward, .nextTrack, .previousTrack])
            if (model.durationMs ?? 0) > 0 { commands.insert(.changePlaybackPosition) }
        }
        if model.next != nil { commands.insert(.nextTrack) }
        if model.previous != nil { commands.insert(.previousTrack) }
        return commands
    }

    /// The title is there to act on: playing, paused or buffering.
    private static func live(_ phase: Phase) -> Bool {
        phase == .playing || phase == .paused || phase == .buffering
    }

    /// Why a command not offered now cannot act: nothing to act on (no
    /// title, ended, failed), else not now (loading, a preroll, no duration).
    private static func refusal(_ model: PlayerModel) -> RemoteCommandStatus {
        switch model.phase {
        case .idle, .ended, .error: .noActionableNowPlayingItem
        default: .commandFailed
        }
    }

    /// The player's own play / pause key (`PlayerModel.handle`): `false`
    /// when the command center acted on the same press already (R-T21a-1),
    /// so the player does not toggle back.
    func inAppPlayPause() -> Bool {
        let at = now()
        if let last = lastRemotePlayPause, at - last < Self.samePressWithin { return false }
        lastInAppPlayPause = at
        return true
    }

    /// A command-center play / pause that is the in-app press again.
    private func samePress() -> Bool {
        let at = now()
        if let last = lastInAppPlayPause, at - last < Self.samePressWithin { return true }
        lastRemotePlayPause = at
        return false
    }

    // MARK: Commands

    /// A command from the system, for this player's title.
    func perform(_ command: RemoteCommand) -> RemoteCommandStatus {
        guard following, center != nil, let model, !model.closed, !model.displaced, model.ownsSession else { return .noActionableNowPlayingItem }
        guard Self.commands(model).contains(command.kind) else { return Self.refusal(model) }
        switch command {
        case .play, .pause, .togglePlayPause:
            // Handled by the player already: nothing more, and it was done.
            if samePress() { return .success }
        default:
            break
        }
        let status = act(command, on: model)
        // What it changed shows at once (a seek's position).
        refresh()
        return status
    }

    /// `command`, offered now (`commands`).
    private func act(_ command: RemoteCommand, on model: PlayerModel) -> RemoteCommandStatus {
        switch command {
        case .nextTrack where model.next != nil:
            model.playNext()
            return .success
        case .previousTrack where model.previous != nil:
            model.playPrevious()
            return .success
        default:
            break
        }
        // Every key shows the controls (the desktop's `onAction`).
        model.poke()
        switch command {
        case .play: return send(.setPause(false), to: model)
        case .pause: return send(.setPause(true), to: model)
        case .togglePlayPause: return send(.togglePause, to: model)
        case .skipForward(let seconds):
            model.seek(by: Self.ms(seconds > 0 ? seconds : Self.skipSeconds))
        case .skipBackward(let seconds):
            model.seek(by: -Self.ms(seconds > 0 ? seconds : Self.skipSeconds))
        case .changePlaybackPosition(let seconds):
            guard seconds.isFinite, seconds >= 0 else { return .commandFailed }
            model.seek(to: Self.ms(seconds))
        case .nextTrack:
            // No next episode: the desktop's `MediaFastForward` (R-T21a-2).
            model.seek(by: PlaybackFlow.seekStepMs)
        case .previousTrack:
            model.seek(by: -PlaybackFlow.seekStepMs)
        }
        return .success
    }

    private func send(_ command: PlayerCommand, to model: PlayerModel) -> RemoteCommandStatus {
        do {
            try model.command(command)
            return .success
        } catch {
            return .commandFailed
        }
    }

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }

    // MARK: Artwork

    private func followArtwork(_ item: MediaItem?) {
        guard let item, item.id != artworkFor else { return }
        artworkFor = item.id
        artwork = nil
        artworkTask?.cancel()
        artworkTask = nil
        guard let ref = item.images.backdrop ?? item.images.thumb ?? item.images.poster else { return }
        let load = loadArtwork
        let id = item.id
        artworkTask = Task { [weak self] in
            let image = await load(ref)
            guard !Task.isCancelled, let self, self.artworkFor == id, let image else { return }
            self.artwork = image
            self.refresh()
        }
    }

    /// The picture the player's placeholder fetched (`.hero`: from the
    /// cache), decoded at `artworkPixels`; `nil` when it cannot be had.
    static func artwork(_ ref: ImageRef, from images: ImageLoader) async -> CGImage? {
        guard let data = try? await images.data(ref, size: .hero) else { return nil }
        return await decode(data)
    }

    @concurrent private static func decode(_ data: Data) async -> CGImage? {
        ArtworkDecoder.decode(data, maxPixels: artworkPixels)
    }
}

// MARK: - The system's

/// `MPRemoteCommandCenter` and `MPNowPlayingInfoCenter`, the same on iOS,
/// iPadOS, tvOS and macOS; macOS also gets `playbackState`.
@MainActor
final class SystemNowPlaying: NowPlayingSystem {
    private var targets: [(command: MPRemoteCommand, token: Any)] = []
    private var artwork: (image: CGImage, item: MPMediaItemArtwork)?

    func setHandler(_ handler: RemoteCommandHandler?) {
        for target in targets { target.command.removeTarget(target.token) }
        targets = []
        guard let handler else { return }
        let center = MPRemoteCommandCenter.shared()
        let interval = [NSNumber(value: NowPlaying.skipSeconds)]
        center.skipForwardCommand.preferredIntervals = interval
        center.skipBackwardCommand.preferredIntervals = interval
        for kind in RemoteCommandKind.allCases {
            let command = Self.command(kind)
            let token = command.addTarget { @Sendable event in
                Self.answer(Self.request(kind, event), handler)
            }
            targets.append((command, token))
        }
    }

    func setEnabled(_ commands: Set<RemoteCommandKind>) {
        for kind in RemoteCommandKind.allCases {
            Self.command(kind).isEnabled = commands.contains(kind)
        }
    }

    func setInfo(_ info: NowPlayingInfo?) {
        let center = MPNowPlayingInfoCenter.default()
        guard let info else {
            artwork = nil
            center.nowPlayingInfo = nil
            #if os(macOS)
            center.playbackState = .stopped
            #endif
            return
        }
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(info.elapsedMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: info.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if let subtitle = info.subtitle { values[MPMediaItemPropertyArtist] = subtitle }
        if let duration = info.durationMs { values[MPMediaItemPropertyPlaybackDuration] = Double(duration) / 1000 }
        if let image = info.artwork { values[MPMediaItemPropertyArtwork] = artwork(image) }
        center.nowPlayingInfo = values
        #if os(macOS)
        center.playbackState = info.rate > 0 ? .playing : .paused
        #endif
    }

    /// One `MPMediaItemArtwork` per picture, kept while it is shown.
    private func artwork(_ image: CGImage) -> MPMediaItemArtwork {
        if let artwork, artwork.image === image { return artwork.item }
        let item = Self.artworkItem(image)
        artwork = (image, item)
        return item
    }

    /// The artwork of `image`. MediaPlayer asks for the picture on its own
    /// queue (`jpegDataWithSize:` while it pushes the info), not on main:
    /// the request handler is made here, off the main actor, so it is not
    /// isolated to it (a closure made in this `@MainActor` class would be,
    /// and Swift 6's runtime check traps when MediaPlayer calls it, the
    /// crash on play of TestFlight 1.0 (1)). It only reads the picture.
    nonisolated static func artworkItem(_ image: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: image.width, height: image.height)
        #if canImport(UIKit)
        let picture = UIImage(cgImage: image)
        #else
        let picture = NSImage(cgImage: image, size: size)
        #endif
        return MPMediaItemArtwork(boundsSize: size) { _ in picture }
    }

    private static func command(_ kind: RemoteCommandKind) -> MPRemoteCommand {
        let center = MPRemoteCommandCenter.shared()
        return switch kind {
        case .play: center.playCommand
        case .pause: center.pauseCommand
        case .togglePlayPause: center.togglePlayPauseCommand
        case .skipForward: center.skipForwardCommand
        case .skipBackward: center.skipBackwardCommand
        case .changePlaybackPosition: center.changePlaybackPositionCommand
        case .nextTrack: center.nextTrackCommand
        case .previousTrack: center.previousTrackCommand
        }
    }

    /// The command an event carries; `nil` for an event of the wrong kind.
    nonisolated private static func request(_ kind: RemoteCommandKind, _ event: MPRemoteCommandEvent) -> RemoteCommand? {
        switch kind {
        case .play: .play
        case .pause: .pause
        case .togglePlayPause: .togglePlayPause
        case .skipForward: (event as? MPSkipIntervalCommandEvent).map { .skipForward(seconds: $0.interval) }
        case .skipBackward: (event as? MPSkipIntervalCommandEvent).map { .skipBackward(seconds: $0.interval) }
        case .changePlaybackPosition: (event as? MPChangePlaybackPositionCommandEvent).map { .changePlaybackPosition(seconds: $0.positionTime) }
        case .nextTrack: .nextTrack
        case .previousTrack: .previousTrack
        }
    }

    /// The handler's answer, on the main actor. MediaPlayer calls the
    /// targets on the main thread in practice (they are added on main), but
    /// does not promise it: a command from another thread is handed to the
    /// main actor without waiting (waiting on main from MediaPlayer's queue
    /// could deadlock) and answered `.success`, never a trap.
    nonisolated static func answer(_ request: RemoteCommand?, _ handler: @escaping RemoteCommandHandler) -> MPRemoteCommandHandlerStatus {
        guard let request else { return .commandFailed }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = handler(request) } }
            return .success
        }
        let status: RemoteCommandStatus = MainActor.assumeIsolated { handler(request) }
        return switch status {
        case .success: .success
        case .commandFailed: .commandFailed
        case .noActionableNowPlayingItem: .noActionableNowPlayingItem
        }
    }
}
