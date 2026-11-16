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
        guard let path = argument("-FlickDemoPlayer") else { return }
        while !app.ready {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        let provider: DemoPlaybackProvider
        do {
            provider = try await DemoPlaybackProvider(file: URL(fileURLWithPath: path))
        } catch {
            log.error("demo file unusable: \(String(describing: error), privacy: .public)")
            return app.show("Demo file unusable: \(error.localizedDescription)")
        }
        await app.catalog.add(provider)
        log.info("demo player: \(provider.item.title, privacy: .public), \(provider.item.sources.first?.video.first.map { "\($0.codec) \($0.width)x\($0.height) \($0.range)" } ?? "no video", privacy: .public)")
        router.play(PlayIntent(item: provider.item.id, lookForPrerolls: false))
        #if os(macOS)
        if let dir = argument("-FlickDemoPlayerSnapshots") { await snapshots(app: app, into: URL(fileURLWithPath: dir)) }
        #endif
    }

    /// `-FlickDemoPlayerMenu <root|audio|subtitles|video|resolution|quality|info|details>`:
    /// the player menu opens on that page once the title plays (captures);
    /// `details` is Playback Info with Technical Details open.
    @MainActor static func openMenu(_ model: PlayerModel) async {
        guard let page = argument("-FlickDemoPlayerMenu") else { return }
        for _ in 0..<600 where model.phase != .playing {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        model.menuOpen = true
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

    /// Playback Info opens with Technical Details (`-FlickDemoPlayerMenu details`).
    static var menuDetails: Bool { argument("-FlickDemoPlayerMenu") == "details" }

    #if os(macOS)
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

/// A one-title server over a local file (debug builds, `PlayerDemo`).
final class DemoPlaybackProvider: PlaybackProvider, Sendable {
    let kind = ProviderKind.jellyfin
    let descriptor: ServerDescriptor
    let item: MediaItem
    private let file: URL

    init(file: URL) async throws {
        self.file = file
        let descriptor = ServerDescriptor(id: ServerID(), kind: .jellyfin, name: "Demo", remoteID: "demo",
                                          baseURL: URL(string: "http://demo.invalid/")!, user: UserProfile(id: "demo", name: "Demo"))
        self.descriptor = descriptor
        let source = try await Self.probe(file)
        item = MediaItem(id: ItemRef(server: descriptor.id, key: "demo"), kind: .movie,
                         title: file.deletingPathExtension().lastPathComponent, year: 2026,
                         runtimeMs: source.durationMs, sources: [source])
    }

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
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let durationMs = Int(duration.seconds * 1000)
        return MediaSource(id: "demo", name: file.lastPathComponent, container: file.pathExtension.lowercased(), sizeBytes: size,
                           bitrate: size.map { durationMs > 0 ? $0 * 8_000 / durationMs : 0 }, durationMs: durationMs,
                           video: video, audio: audio)
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "?"
    }

    // MARK: MediaProvider

    func status() async -> ServerStatus { .online(latencyMs: 0, url: descriptor.baseURL) }
    func libraries() async throws -> [Library] { [] }
    func home() async throws -> [HomeRow] { [] }
    func items(_ query: ItemQuery) async throws -> FlickCore.Page<MediaItem> { FlickCore.Page(items: [], start: 0, total: 0) }
    func item(_ id: ItemRef) async throws -> MediaItem { item }
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] { [] }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { [] }
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent { Adjacent() }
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
    func markers(_ id: ItemRef) async throws -> [Marker] { [] }
}
#endif
