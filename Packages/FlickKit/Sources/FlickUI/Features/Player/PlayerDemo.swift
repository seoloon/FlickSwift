#if DEBUG
import Foundation
import AVFoundation
import CoreMedia
import OSLog
import FlickCore
import FlickPlayer
#if os(macOS)
import AppKit
#endif

/// `-FlickDemoPlayer <path>` (debug builds): plays a local file through the
/// real session and engines, for screenshots and the final check. The file
/// is served by a `DemoPlaybackProvider` whose `MediaSource` is probed with
/// `AVURLAsset`. Demo launches run over a throwaway folder and in-memory
/// secrets (`AppModel.launch`): the real settings are never touched.
///
/// macOS, `-FlickDemoPlayerSnapshots <dir>`: the window as a picture 1 s
/// after the title starts (controls up) and 5 s after (3.5 s later they are
/// hidden), as `player-visible.png` / `player-hidden.png`. The picture is
/// drawn by Metal / AVFoundation and does not show in these captures.
///
/// `-FlickDemoPlayerSeries`: the file plays as S1:E2 of a made-up series
/// (two seasons, five episodes, an intro and a credits marker near the
/// end), for Skip, Up Next, previous / next and the Episodes panel.
/// `-FlickDemoPlayerAt <seconds>` seeks there once it plays (negative: from
/// the end). macOS, `-FlickDemoPlayerFullscreen`: *Fullscreen on play* is
/// on (in the demo's throwaway settings), and 7 s after the title plays
/// Back is pressed twice (leaves full screen, then the player), with the
/// window's state logged at each step.
///
/// `-FlickDemoPlayerPiP` (task 17), once the title plays. macOS: the mini
/// player opens; 2 s later the window is logged and captured
/// (`mini-playing.png`), then paused so the overlay shows
/// (`mini-paused.png`), then back to the full player (`mini-back.png`), in
/// the `-FlickDemoPlayerSnapshots` folder. Elsewhere: system Picture in
/// Picture through the player's button, with what the system answers logged
/// (supported, route, active). `-FlickDemoPlayerPiPIgnoreSupport`: see
/// `pictureInPicture(_:)`. `-FlickDemoPlayerAirPlay`: see `airPlay(_:)`.
///
/// `-FlickDemoPlayerResume <seconds>` (task 20): the movie was left that far
/// in. Its page opens instead of the player; 6 s later the page's first play
/// button ("Resume · …" with the default *Resume* setting) is pressed, as
/// `DetailView` presses it. With `-FlickDemoPlayerResumeBack <seconds>`, Back
/// leaves the player that long after it plays: the page shows the progress made.
enum PlayerDemo {
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "demo")

    static func argument(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let at = args.firstIndex(of: flag), at + 1 < args.count else { return nil }
        return args[at + 1]
    }

    /// Opens the player on the file once the (empty) server list is restored:
    /// restoring replaces the catalogue's providers.
    @MainActor static func start(app: AppModel, router: Router) async {
        // `-FlickShowcase`: the catalogue's `video` plays as its title (no path needed after `-FlickDemoPlayer`).
        let showcase = ShowcaseCatalog.current?.video
        guard ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayer"),
              let file = showcase?.file ?? argument("-FlickDemoPlayer").map({ URL(fileURLWithPath: $0) }) else { return }
        while !app.ready {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        let provider: DemoPlaybackProvider
        do {
            provider = try await DemoPlaybackProvider(file: file, series: ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayerSeries"),
                                                      resumeMs: (argument("-FlickDemoPlayerResume").flatMap(Int.init) ?? 0) * 1000,
                                                      shown: showcase?.item, serverName: ShowcaseCatalog.current?.server.name ?? "Demo")
        } catch {
            log.error("demo file unusable: \(String(describing: error), privacy: .public)")
            return app.show("Demo file unusable: \(error.localizedDescription)")
        }
        await app.catalog.add(provider)
        if showcase != nil { await HomeDemo.seed(app.imageCache) }
        #if os(macOS)
        // A demo launch runs over a throwaway folder: nothing real is written.
        if ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayerFullscreen") {
            app.settings.playback.fullscreenOnPlay = true
            // Launched from a shell the app is not active, and AppKit ignores
            // a full-screen toggle of a window that is not key.
            NSApp.activate()
        }
        #endif
        log.info("demo player: \(provider.item.title, privacy: .public), \(provider.item.sources.first?.video.first.map { "\($0.codec) \($0.width)x\($0.height) \($0.range)" } ?? "no video", privacy: .public)")
        if provider.item.user.positionMs > 0 { return await resumeTour(app: app, router: router, item: provider.item) }
        router.play(PlayIntent(item: provider.item.id, lookForPrerolls: false))
        #if os(macOS)
        if let dir = argument("-FlickDemoPlayerSnapshots") { await snapshots(app: app, into: URL(fileURLWithPath: dir)) }
        #endif
    }

    /// `-FlickDemoPlayerResume`: the page, then its first play button, then
    /// (`-FlickDemoPlayerResumeBack`) Back once the title has played a while.
    @MainActor private static func resumeTour(app: AppModel, router: Router, item: MediaItem) async {
        router.go(.item(item.id, section: router.section))
        do { try await Task.sleep(for: .seconds(6)) } catch { return }
        guard let button = DetailView.playButtons(item: app.overridden(item), resume: app.settings.playback.resume).first else { return }
        log.info("demo resume: pressing \(button.label, privacy: .public), start \(button.intent.startMs) ms")
        DetailView.press(button, router: router)
        guard let back = argument("-FlickDemoPlayerResumeBack").flatMap(Int.init) else { return }
        let session = app.player
        for _ in 0..<600 where session.snapshot.phase != .playing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        log.info("demo resume: playing at \(session.snapshot.positionMs) ms")
        do { try await Task.sleep(for: .seconds(back)) } catch { return }
        log.info("demo resume: Back at \(session.snapshot.positionMs) ms")
        router.back()
    }

    /// `-FlickDemoPlayerMenu <root|audio|subtitles|video|resolution|quality|info|details|episodes>`:
    /// the player menu opens on that page once the title plays (captures);
    /// `details` is Playback Info with Technical Details open, `episodes`
    /// the Episodes panel. `-FlickDemoPlayerAt` seeks first. On tvOS the
    /// info panel opens instead of the menu, on that page's tab.
    @MainActor static func openMenu(_ model: PlayerModel) async {
        let page = argument("-FlickDemoPlayerMenu")
        let at = argument("-FlickDemoPlayerAt").flatMap(Int.init)
        #if os(macOS)
        if ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayerFullscreen") { return await fullscreenTour(model) }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayerPiP") { return await pictureInPictureTour(model) }
        guard page != nil || at != nil else { return }
        for _ in 0..<600 where model.phase != .playing || model.timeline.durationMs == nil {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        if let at, let duration = model.timeline.durationMs {
            model.seek(to: at < 0 ? duration + at * 1000 : at * 1000)
            log.info("demo seek: \(at) s")
        }
        guard let page else { return }
        if page == "episodes" {
            model.episodesOpen = true
            return log.info("demo panel: episodes")
        }
        #if os(tvOS)
        // No menu on tvOS: the info panel opens on the page's tab.
        model.infoPanelOpen = true
        #else
        model.menuOpen = true
        #endif
        model.menuPage = switch page {
        case "audio": .audio
        case "subtitles": .subtitles
        case "video": .video
        case "resolution": .resolution
        case "quality": .quality
        case "info", "details": .info
        default: .root
        }
        log.info("demo menu: \(page, privacy: .public)")
    }

    /// `-FlickDemoPlayerPiPIgnoreSupport`: the PiP controller does not ask
    /// `isPictureInPictureSupported` first (it says no on the iPhone
    /// simulator), so the relaunch on the system player and what AVKit then
    /// answers can be watched there. Never in a release build.
    @MainActor static func pictureInPicture(_ session: PlayerSession) -> PiPController? {
        guard ProcessInfo.processInfo.arguments.contains("-FlickDemoPlayerPiPIgnoreSupport") else { return nil }
        log.info("demo pip: isPictureInPictureSupported=\(SystemPictureInPictureController.isSupported), ignored")
        return PiPController(session: session, supported: true)
    }

    /// `-FlickDemoPlayerAirPlay <name>` (task 18): a simulated AirPlay route
    /// named `name` is chosen 4 s after the player opens, and the system
    /// player's video counts as on the receiver: the title is relaunched
    /// for it, and the player says "Casting to <name>". With
    /// `-FlickDemoPlayerAirPlayFor <seconds>`, the route goes back to this
    /// device after that long. No real receiver is involved.
    @MainActor static func airPlay(_ session: PlayerSession) -> AirPlayCoordinator? {
        guard let name = argument("-FlickDemoPlayerAirPlay") else { return nil }
        let routes = DemoAirPlayRoutes()
        let leaveAfter = argument("-FlickDemoPlayerAirPlayFor").flatMap(Int.init)
        Task { @MainActor in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            log.info("demo airplay: route \(name, privacy: .public) chosen")
            routes.route = AirPlayRoute(name: name)
            guard let leaveAfter else { return }
            do { try await Task.sleep(for: .seconds(leaveAfter)) } catch { return }
            log.info("demo airplay: route back to this device")
            routes.route = nil
        }
        return AirPlayCoordinator(session: session, routes: routes)
    }

    /// A route set by the demo; the system player's video is "on the
    /// receiver" whenever the route is chosen and the engine is AVPlayer.
    @MainActor private final class DemoAirPlayRoutes: AirPlayRouteSource {
        var route: AirPlayRoute? {
            didSet { onChange?() }
        }
        var videoOnReceiver: Bool { route != nil && native }
        var onChange: (@MainActor () -> Void)?
        private var native = false

        func watch(_ engine: (any PlayerEngine)?) {
            native = engine?.kind == .native
            log.info("demo airplay: engine \(engine?.kind.rawValue ?? "none", privacy: .public)")
            onChange?()
        }
    }

    /// `-FlickDemoPlayerPiP`: the mini player (macOS) or system Picture in Picture.
    @MainActor private static func pictureInPictureTour(_ model: PlayerModel) async {
        for _ in 0..<600 where model.phase != .playing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        #if os(macOS)
        func window() -> String {
            guard let w = NSApp.windows.first(where: { $0.isVisible }) else { return "-" }
            return "frame \(Int(w.frame.minX)),\(Int(w.frame.minY)) \(Int(w.frame.width))x\(Int(w.frame.height)) level \(w.level.rawValue) screen \(w.screen.map { "\(Int($0.visibleFrame.width))x\(Int($0.visibleFrame.height))" } ?? "-")"
        }
        let dir = argument("-FlickDemoPlayerSnapshots").map { URL(fileURLWithPath: $0) }
        log.info("demo pip: full player, \(window(), privacy: .public)")
        model.pictureInPicture()
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        log.info("demo pip: mini player=\(model.miniPlayer), \(window(), privacy: .public)")
        if let dir { snapshot(dir.appendingPathComponent("mini-playing.png"), session: model.session) }
        model.togglePause()
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        if let dir { snapshot(dir.appendingPathComponent("mini-paused.png"), session: model.session) }
        log.info("demo pip: system PiP possible=\(model.pip.isPossible) route=\(String(describing: model.pip.route), privacy: .public)")
        model.togglePause()
        _ = model.handle(.back, onTimeline: true)
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        log.info("demo pip: back, mini player=\(model.miniPlayer), closed=\(model.closed), \(window(), privacy: .public)")
        if let dir { snapshot(dir.appendingPathComponent("mini-back.png"), session: model.session) }
        #else
        log.info("demo pip: supported=\(SystemPictureInPictureController.isSupported) route=\(String(describing: model.pip.route), privacy: .public) engine=\(model.session.engine?.kind.rawValue ?? "-", privacy: .public)")
        model.pictureInPicture()
        for second in 1...12 {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            // The controls stay up for the captures (the button's state).
            model.poke()
            log.info("demo pip: +\(second) s active=\(model.pip.isActive) engine=\(model.session.engine?.kind.rawValue ?? "-", privacy: .public) phase=\(model.phase.rawValue, privacy: .public) position=\(model.positionMs)")
        }
        #endif
    }

    /// Playback Info opens with Technical Details (`-FlickDemoPlayerMenu details`).
    static var menuDetails: Bool { argument("-FlickDemoPlayerMenu") == "details" }

    #if os(macOS)
    /// Back twice, 7 s after the title plays: full screen, then the player.
    @MainActor private static func fullscreenTour(_ model: PlayerModel) async {
        for _ in 0..<600 where model.phase != .playing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        func window() -> String {
            NSApp.windows.first { $0.isVisible }.map { $0.styleMask.contains(.fullScreen) ? "full screen" : "windowed" } ?? "-"
        }
        log.info("demo fullscreen: playing, model=\(model.fullscreen), window \(window(), privacy: .public)")
        do { try await Task.sleep(for: .seconds(7)) } catch { return }
        _ = model.handle(.back, onTimeline: true)
        log.info("demo fullscreen: Back, model=\(model.fullscreen), closed=\(model.closed)")
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        log.info("demo fullscreen: after the transition, window \(window(), privacy: .public)")
        _ = model.handle(.back, onTimeline: true)
        log.info("demo fullscreen: Back again, closed=\(model.closed)")
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        log.info("demo fullscreen: player closed, window \(window(), privacy: .public)")
    }

    @MainActor private static func snapshots(app: AppModel, into dir: URL) async {
        let session = app.player
        for _ in 0..<600 where session.snapshot.phase != .playing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        log.info("demo player: playing")
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        snapshot(dir.appendingPathComponent("player-visible.png"), session: session)
        do { try await Task.sleep(for: .seconds(4)) } catch { return }
        snapshot(dir.appendingPathComponent("player-hidden.png"), session: session)
    }

    @MainActor private static func snapshot(_ file: URL, session: PlayerSession) {
        guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        let s = session.snapshot
        log.info("demo snapshot \(file.lastPathComponent, privacy: .public): phase=\(s.phase.rawValue, privacy: .public) position=\(s.positionMs) engine=\(s.engine?.rawValue ?? "-", privacy: .public)")
    }
    #endif
}

/// A server over a local file (debug builds, `PlayerDemo`): one movie, or
/// a made-up series whose every episode plays that file.
final class DemoPlaybackProvider: PlaybackProvider, Sendable {
    let kind = ProviderKind.jellyfin
    let descriptor: ServerDescriptor
    /// What the demo plays first: the movie, or S1:E2.
    let item: MediaItem
    private let file: URL
    /// The series' seasons and their episodes, in order (empty for a movie).
    private let seasons: [MediaItem]
    private let episodes: [ItemRef: [MediaItem]]
    private let durationMs: Int

    /// `resumeMs`: how far in the movie was left (its resume point).
    /// `shown`: the title the movie plays as (`-FlickShowcase`), else the file's name.
    init(file: URL, series: Bool = false, resumeMs: Int = 0, shown: MediaItem? = nil, serverName: String = "Demo") async throws {
        self.file = file
        let descriptor = ServerDescriptor(id: ServerID(), kind: .jellyfin, name: serverName, remoteID: "demo",
                                          baseURL: URL(string: "http://demo.invalid/")!, user: UserProfile(id: "demo", name: "Demo"))
        self.descriptor = descriptor
        let source: MediaSource
        do {
            source = try await Self.probe(file)
        } catch where shown != nil {
            // AVFoundation does not open Matroska (the showcase's film): the file as the catalogue
            // says, without streams; the engine plays it direct with mpv, which finds them itself.
            source = MediaSource(id: "demo", name: file.lastPathComponent, container: file.pathExtension.lowercased(), durationMs: shown?.runtimeMs)
        }
        durationMs = source.durationMs ?? 0
        let ref = { (key: String) in ItemRef(server: descriptor.id, key: key) }
        guard series else {
            var movie = MediaItem(id: ref("demo"), kind: .movie, title: file.deletingPathExtension().lastPathComponent, year: 2026,
                                  runtimeMs: source.durationMs, user: UserState(positionMs: resumeMs), sources: [source])
            if let shown {
                // Its words and artwork (the artwork stays the catalogue's, already in the image cache).
                movie.title = shown.title
                movie.year = shown.year
                movie.tagline = shown.tagline
                movie.overview = shown.overview
                movie.genres = shown.genres
                movie.images = shown.images
            }
            item = movie
            seasons = []
            episodes = [:]
            return
        }
        let show = ref("demo-series")
        let titles = [["The Long Night", "Northern Lights", "Harbour"], ["Second Spring", "Open Water"]]
        var seasons: [MediaItem] = []
        var episodes: [ItemRef: [MediaItem]] = [:]
        for (s, names) in titles.enumerated() {
            let season = ref("demo-s\(s + 1)")
            seasons.append(MediaItem(id: season, kind: .season, title: "Season \(s + 1)",
                                     episode: EpisodeInfo(series: show, seriesTitle: "Demo Series", seasonNumber: s + 1)))
            episodes[season] = names.enumerated().map { e, name in
                // S1:E1 watched, S1:E3 half watched: the panel's check and progress.
                let user = s == 0 && e == 0 ? UserState(played: true) : s == 0 && e == 2 ? UserState(positionMs: (source.durationMs ?? 0) / 2) : UserState()
                return MediaItem(id: ref("demo-s\(s + 1)e\(e + 1)"), kind: .episode, title: name, runtimeMs: source.durationMs, user: user,
                                 episode: EpisodeInfo(series: show, seriesTitle: "Demo Series", season: season, seasonNumber: s + 1, episodeNumber: e + 1),
                                 sources: [source])
            }
        }
        self.seasons = seasons
        self.episodes = episodes
        item = episodes[seasons[0].id]![1]
    }

    private var allEpisodes: [MediaItem] { seasons.flatMap { episodes[$0.id] ?? [] } }

    /// The file as a server would describe it: container, streams, duration.
    static func probe(_ file: URL) async throws -> MediaSource {
        let asset = AVURLAsset(url: file)
        let duration = try await asset.load(.duration)
        var index = 0
        var video: [VideoStream] = []
        for track in try await asset.loadTracks(withMediaType: .video) {
            let (formats, size, fps, rate) = try await track.load(.formatDescriptions, .naturalSize, .nominalFrameRate, .estimatedDataRate)
            guard let format = formats.first else { continue }
            let subtype = CMFormatDescriptionGetMediaSubType(format)
            let codec: VideoCodec = switch subtype {
            case kCMVideoCodecType_H264: .h264
            case kCMVideoCodecType_HEVC, 0x6876_6331 /* hev1 */: .hevc
            default: .other(fourCC(subtype))
            }
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let range: DynamicRange = switch transfer {
            case String(kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ): .hdr10
            case String(kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG): .hlg
            default: .sdr
            }
            let bits = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
            video.append(VideoStream(index: index, codec: codec, width: Int(size.width), height: Int(size.height),
                                     bitDepth: bits ?? (range == .sdr ? 8 : 10), frameRate: Double(fps), bitrate: Int(rate),
                                     range: range, isDefault: video.isEmpty))
            index += 1
        }
        var audio: [AudioStream] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (formats, rate) = try await track.load(.formatDescriptions, .estimatedDataRate)
            guard let format = formats.first else { continue }
            let subtype = CMFormatDescriptionGetMediaSubType(format)
            let codec: FlickCore.AudioCodec = switch subtype {
            case kAudioFormatMPEG4AAC: .aac
            case kAudioFormatAC3: .ac3
            case kAudioFormatEnhancedAC3: .eac3
            default: .other(fourCC(subtype))
            }
            let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
            audio.append(AudioStream(index: index, codec: codec, channels: Int(description?.mChannelsPerFrame ?? 2),
                                     sampleRate: description.map { Int($0.mSampleRate) }, bitrate: Int(rate), isDefault: audio.isEmpty))
            index += 1
        }
        // Text subtitles muxed in the file (MP4 `tx3g` / `mov_text`): the menu lists them as a server would.
        var subtitles: [SubtitleStream] = []
        for kind in [AVMediaType.subtitle, .text] {
            for track in try await asset.loadTracks(withMediaType: kind) {
                let (tag, code) = try await track.load(.extendedLanguageTag, .languageCode)
                subtitles.append(SubtitleStream(index: index, format: .srt, language: tag ?? code))
                index += 1
            }
        }
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let durationMs = Int(duration.seconds * 1000)
        return MediaSource(id: "demo", name: file.lastPathComponent, container: file.pathExtension.lowercased(), sizeBytes: size,
                           bitrate: size.map { durationMs > 0 ? $0 * 8_000 / durationMs : 0 }, durationMs: durationMs,
                           video: video, audio: audio, subtitles: subtitles)
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "?"
    }

    // MARK: MediaProvider

    func status() async -> ServerStatus { .online(latencyMs: 0, url: descriptor.baseURL) }
    func libraries() async throws -> [Library] { [] }
    func home() async throws -> [HomeRow] { [] }
    func items(_ query: ItemQuery) async throws -> FlickCore.Page<MediaItem> { FlickCore.Page(items: [], start: 0, total: 0) }
    func item(_ id: ItemRef) async throws -> MediaItem { allEpisodes.first { $0.id == id } ?? item }
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] {
        kind == .series ? seasons : episodes[id] ?? []
    }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { [] }
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent {
        let all = allEpisodes
        guard let at = all.firstIndex(where: { $0.id == id }) else { return Adjacent() }
        return Adjacent(previous: at > 0 ? all[at - 1] : nil, next: at + 1 < all.count ? all[at + 1] : nil)
    }
    func setPlayed(_ id: ItemRef, _ played: Bool) async throws {}
    func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {}
    func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL { throw FlickError.unsupported("demo artwork") }
    func authHeaders() -> [String: String] { [:] }

    // MARK: PlaybackProvider

    func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo {
        PlaybackInfo(item: id, offers: item.sources.map { SourceOffer(source: $0, policy: .permissive) })
    }

    func stream(_ request: StreamRequest) async throws -> StreamTarget { StreamTarget(url: file) }
    func report(_ report: PlaybackReport) async throws {}
    /// The series: an intro from 2 s to 14 s, the credits over the last 12 s.
    func markers(_ id: ItemRef) async throws -> [Marker] {
        guard !seasons.isEmpty, durationMs > 30_000 else { return [] }
        return [Marker(kind: .intro, startMs: 2_000, endMs: 14_000), Marker(kind: .credits, startMs: durationMs - 12_000, endMs: durationMs)]
    }
}
#endif
