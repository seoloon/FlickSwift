import AVFoundation
import CoreMedia
import FlickCore

/// What `AVPlayerEngine` learns from an opened asset, with AVFoundation's
/// asynchronous `load` APIs (never a blocking read on the main thread): the
/// media selection groups, the video track's colour signalling, the audio
/// format and the chapters.
@MainActor
struct NativeMedia {
    var groups: [TrackType: AVMediaSelectionGroup] = [:]
    /// The asset's audio tracks, for an asset without an audible group.
    var audioTracks: [NativeTracks.Option] = []
    /// The video format; `nil` while none is readable (an HLS item before
    /// its tracks appear: `AVPlayerEngine` asks again when they do).
    var video: Video?
    var audioIn: AudioParams?
    var chapters: [Chapter] = []

    /// What the video track's format says.
    struct Video: Hashable, Sendable {
        /// The stream's real transfer function (`pq`, `hlg`, `bt.1886`), the
        /// input of `Reconcile.video`.
        var gamma: String
        var primaries: String?
        /// The track's nominal frame rate (the measure `NativeDisplayCriteria` takes).
        var frameRate: Double?
    }

    /// Reads the video format of an item (injected in tests).
    typealias VideoProbe = @MainActor (AVURLAsset, AVPlayerItem) async -> Video?

    static func load(_ asset: AVURLAsset, item: AVPlayerItem, video probe: VideoProbe) async -> NativeMedia {
        var media = NativeMedia()
        if let group = try? await asset.loadMediaSelectionGroup(for: .audible) { media.groups[.audio] = group }
        if let group = try? await asset.loadMediaSelectionGroup(for: .legible) { media.groups[.sub] = group }
        media.video = await probe(asset, item)

        let audio = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        var playing: AVAssetTrack?
        for track in audio {
            let (language, enabled) = (try? await track.load(.extendedLanguageTag, .isEnabled)) ?? (nil, false)
            media.audioTracks.append(NativeTracks.Option(language: language, selected: enabled))
            if enabled, playing == nil { playing = track }
        }
        if let track = playing ?? audio.first { media.audioIn = await audioParams(of: track) }

        for group in await chapterGroups(asset) {
            guard let start = AVPlayerEngine.ms(group.timeRange.start) else { continue }
            let titleItem = AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle).first
            let title = try? await titleItem?.load(.stringValue)
            media.chapters.append(Chapter(title: title ?? nil, startMs: start))
        }
        return media
    }

    /// The first video track's format: the asset's track, or for a stream
    /// (HLS, whose asset lists no tracks) the item's, once it has one with a
    /// format description.
    static func video(_ asset: AVURLAsset, item: AVPlayerItem) async -> Video? {
        var tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        if tracks.isEmpty { tracks = item.tracks.compactMap(\.assetTrack).filter { $0.mediaType == .video } }
        guard let track = tracks.first,
              let (formats, fps) = try? await track.load(.formatDescriptions, .nominalFrameRate),
              let format = formats.first else { return nil }
        return Video(gamma: gamma(format), primaries: primaries(format), frameRate: fps > 0 ? Double(fps) : nil)
    }

    /// Chapters in the user's languages, else in the first locale the file
    /// has (an untagged chapter track matches no preferred language).
    private static func chapterGroups(_ asset: AVURLAsset) async -> [AVTimedMetadataGroup] {
        let preferred = (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)) ?? []
        guard preferred.isEmpty, let locale = (try? await asset.load(.availableChapterLocales))?.first else { return preferred }
        return (try? await asset.loadChapterMetadataGroups(withTitleLocale: locale, containingItemsWithCommonKeys: [.commonKeyTitle])) ?? []
    }

    /// The audio parameters of the enabled audio track of `item` (after a
    /// selection change).
    static func playingAudio(_ item: AVPlayerItem) async -> AudioParams? {
        guard let track = item.tracks.first(where: { $0.isEnabled && $0.assetTrack?.mediaType == .audio })?.assetTrack else { return nil }
        return await audioParams(of: track)
    }

    static func audioParams(of track: AVAssetTrack) async -> AudioParams? {
        guard let format = (try? await track.load(.formatDescriptions))?.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return nil }
        return AudioParams(
            format: audioFormat(asbd.mFormatID),
            channels: layout(Int(asbd.mChannelsPerFrame)),
            sampleRate: asbd.mSampleRate > 0 ? Int(asbd.mSampleRate) : nil
        )
    }

    // MARK: - Names (mpv's, so Technical Details reads the same on both engines)

    nonisolated static func gamma(_ format: CMFormatDescription) -> String {
        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        return transfer.flatMap { transfers[$0] } ?? "bt.1886"
    }

    nonisolated static func primaries(_ format: CMFormatDescription) -> String? {
        let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String
        return primaries.flatMap { primaryNames[$0] }
    }

    private nonisolated static let transfers: [String: String] = [
        kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String: "pq",
        kCVImageBufferTransferFunction_ITU_R_2100_HLG as String: "hlg",
    ]

    private nonisolated static let primaryNames: [String: String] = [
        kCVImageBufferColorPrimaries_ITU_R_2020 as String: "bt.2020",
        kCVImageBufferColorPrimaries_ITU_R_709_2 as String: "bt.709",
        kCVImageBufferColorPrimaries_P3_D65 as String: "display-p3",
        kCVImageBufferColorPrimaries_DCI_P3 as String: "dci-p3",
        kCVImageBufferColorPrimaries_SMPTE_C as String: "bt.601-525",
        kCVImageBufferColorPrimaries_EBU_3213 as String: "bt.601-625",
    ]

    nonisolated static func audioFormat(_ id: AudioFormatID) -> String {
        switch id {
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD: return "aac"
        case kAudioFormatAC3: return "ac3"
        case kAudioFormatEnhancedAC3: return "eac3"
        case kAudioFormatLinearPCM: return "pcm"
        case kAudioFormatAppleLossless: return "alac"
        case kAudioFormatFLAC: return "flac"
        case kAudioFormatOpus: return "opus"
        case kAudioFormatMPEGLayer3: return "mp3"
        default:
            let bytes = withUnsafeBytes(of: id.bigEndian) { Array($0) }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
    }

    /// mpv's channel layout names.
    nonisolated static func layout(_ channels: Int) -> String? {
        switch channels {
        case ..<1: nil
        case 1: "mono"
        case 2: "stereo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(channels)ch"
        }
    }
}
