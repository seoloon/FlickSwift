// Writes the player's test media with AVAssetWriter, then checks it with AVURLAsset.
//
//   swift scripts/make-sample-media.swift <outdir>
//
// - sdr-h264.mp4  : 10 s, 1920×1080 H.264 (BT.709), AAC stereo, one chapter ("Chapter 1").
// - hdr10-hevc.mp4: 10 s, 1920×1080 HEVC Main10 (420YpCbCr10BiPlanarVideoRange), BT.2020 / PQ.
//
// The picture is a grey ramp with a white bar that sweeps across it, so two
// screenshots taken a moment apart show that the video moves.
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

let width = 1920, height = 1080, fps: Int32 = 30, seconds = 10
let frameCount = Int(fps) * seconds
let sampleRate = 48_000

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-sample-media: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("usage: swift scripts/make-sample-media.swift <outdir>") }
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// MARK: - Picture

/// Fills a bi-planar 4:2:0 buffer (8-bit or 10-bit-in-16) with the ramp and the sweeping bar.
/// One row is computed per frame, then copied to every line: fast even without optimisation.
func fill(_ buffer: CVPixelBuffer, frame: Int, tenBit: Bool) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let barStart = (frame * 24) % width, barWidth = 96
    // Video range: Y 16…235 (8-bit) / 64…940 (10-bit); chroma neutral at 128 / 512.
    let (lo, hi, neutral) = tenBit ? (64, 940, 512) : (16, 235, 128)
    var row = [Int](repeating: 0, count: width)
    for x in 0..<width {
        let inBar = x >= barStart && x < barStart + barWidth
        row[x] = inBar ? hi : lo + (hi - lo) * x / (width * 2)
    }
    func plane(_ index: Int, value: (Int) -> Int, samples: Int) {
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, index)!
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, index)
        let lines = CVPixelBufferGetHeightOfPlane(buffer, index)
        if tenBit {
            let first = base.assumingMemoryBound(to: UInt16.self)
            // 10 significant bits in the high bits of each 16-bit word.
            for i in 0..<samples { first[i] = UInt16(value(i) << 6) }
        } else {
            let first = base.assumingMemoryBound(to: UInt8.self)
            for i in 0..<samples { first[i] = UInt8(value(i)) }
        }
        for line in 1..<lines { memcpy(base + line * stride, base, stride) }
    }
    plane(0, value: { row[$0] }, samples: width)
    // Interleaved Cb/Cr: a slight blue tint on the left half, neutral elsewhere.
    plane(1, value: { i in (i / 2) < width / 4 && i % 2 == 0 ? neutral + neutral / 8 : neutral }, samples: width)
}

// MARK: - Sound

/// 100 ms of 16-bit stereo PCM: 440 Hz left, 660 Hz right.
func toneBuffer(startFrame: Int, frames: Int, format: CMAudioFormatDescription) -> CMSampleBuffer {
    var pcm = [Int16](repeating: 0, count: frames * 2)
    for i in 0..<frames {
        let t = Double(startFrame + i) / Double(sampleRate)
        pcm[i * 2] = Int16(sin(2 * .pi * 440 * t) * 8_000)
        pcm[i * 2 + 1] = Int16(sin(2 * .pi * 660 * t) * 8_000)
    }
    let bytes = pcm.count * MemoryLayout<Int16>.size
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
    pcm.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
    var sample: CMSampleBuffer?
    let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: nil, dataBuffer: block!, formatDescription: format, sampleCount: frames,
        presentationTimeStamp: CMTime(value: CMTimeValue(startFrame), timescale: CMTimeScale(sampleRate)),
        packetDescriptions: nil, sampleBufferOut: &sample)
    guard status == noErr, let sample else { fail("audio sample buffer: \(status)") }
    return sample
}

// MARK: - Chapter (QuickTime text track referenced by the video track)

/// A 'tx3g' sample entry (3GPP TS 26.245), big-endian, built byte by byte.
func chapterFormat() -> CMFormatDescription {
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v & 0xFFFF) }
    let font = Array("Sans-Serif".utf8)
    let fontTable = u32(4 + 4 + 2 + 2 + 1 + font.count) + Array("ftab".utf8) + u16(1) + u16(1) + [UInt8(font.count)] + font
    var body: [UInt8] = [0, 0, 0, 0, 0, 0] + u16(1)          // reserved, data reference index
    body += u32(0)                                             // display flags
    body += [0, 0]                                             // horizontal / vertical justification
    body += [0, 0, 0, 255]                                     // background RGBA
    body += u16(0) + u16(0) + u16(height) + u16(width)         // default text box: top, left, bottom, right
    body += u16(0) + u16(0) + u16(1) + [0, 12] + [255, 255, 255, 255] // style: start, end, font id, face, size, RGBA
    body += fontTable
    let entry = u32(8 + body.count) + Array("tx3g".utf8) + body
    var format: CMFormatDescription?
    let status = entry.withUnsafeBufferPointer {
        CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
            allocator: nil, bigEndianTextDescriptionData: $0.baseAddress!, size: entry.count, flavor: nil,
            mediaType: kCMMediaType_Text, formatDescriptionOut: &format)
    }
    guard status == noErr, let format else { fail("chapter format: \(status)") }
    return format
}

/// A 3GPP text sample: 16-bit big-endian length, then the UTF-8 title.
func chapterSample(_ title: String, duration: CMTime, format: CMFormatDescription) -> CMSampleBuffer {
    let utf8 = Array(title.utf8)
    let bytes = [UInt8(utf8.count >> 8), UInt8(utf8.count & 0xFF)] + utf8
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block)
    bytes.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes.count) }
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
    var size = bytes.count
    var sample: CMSampleBuffer?
    let status = CMSampleBufferCreate(allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
                                      formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                      sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
    guard status == noErr, let sample else { fail("chapter sample: \(status)") }
    return sample
}

// MARK: - Writer

func write(_ name: String, hdr: Bool) {
    let url = outDir.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { fail("cannot create \(name)") }
    // `moov` first, as a server would stream it (a plain HTTP server without ranges can then serve it).
    writer.shouldOptimizeForNetworkUse = true

    let colour: [String: Any] = hdr
        ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
           AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
           AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
           AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
           AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    var compression: [String: Any] = [AVVideoAverageBitRateKey: 8_000_000, AVVideoExpectedSourceFrameRateKey: fps]
    compression[AVVideoProfileLevelKey] = hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
        AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: colour,
        AVVideoCompressionPropertiesKey: compression,
    ])
    video.expectsMediaDataInRealTime = false
    let pixelFormat = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    ])
    guard writer.canAdd(video) else { fail("\(name): cannot add the video input") }
    writer.add(video)

    var audio: AVAssetWriterInput?
    var audioFormat: CMAudioFormatDescription?
    var chapters: AVAssetWriterInput?
    if !hdr {
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
        ])
        a.expectsMediaDataInRealTime = false
        guard writer.canAdd(a) else { fail("\(name): cannot add the audio input") }
        writer.add(a)
        audio = a
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &audioFormat)

        let c = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: chapterFormat())
        c.marksOutputTrackAsEnabled = false
        c.expectsMediaDataInRealTime = false
        guard writer.canAdd(c) else { fail("\(name): cannot add the chapter input") }
        writer.add(c)
        let association = AVAssetTrack.AssociationType.chapterList.rawValue
        guard video.canAddTrackAssociation(withTrackOf: c, type: association) else { fail("\(name): no chapter association") }
        video.addTrackAssociation(withTrackOf: c, type: association)
        chapters = c
    }

    guard writer.startWriting() else { fail("\(name): \(writer.error.map { "\($0)" } ?? "startWriting")") }
    writer.startSession(atSourceTime: .zero)

    let total = CMTime(value: CMTimeValue(seconds), timescale: 1)
    var frame = 0, audioFrame = 0, chapterDone = chapters == nil
    let audioChunk = sampleRate / 10
    while frame < frameCount || (audio != nil && audioFrame < sampleRate * seconds) || !chapterDone {
        var progressed = false
        if let c = chapters, !chapterDone, c.isReadyForMoreMediaData {
            guard c.append(chapterSample("Chapter 1", duration: total, format: chapterFormat())) else { fail("\(name): chapter append") }
            c.markAsFinished()
            chapterDone = true
            progressed = true
        }
        if frame < frameCount, video.isReadyForMoreMediaData {
            guard let pool = adaptor.pixelBufferPool else { fail("\(name): no pixel buffer pool") }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { fail("\(name): no pixel buffer") }
            fill(buffer, frame: frame, tenBit: hdr)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)) else {
                fail("\(name): video append: \(writer.error.map { "\($0)" } ?? "?")")
            }
            frame += 1
            if frame == frameCount { video.markAsFinished() }
            progressed = true
        }
        if let a = audio, let audioFormat, audioFrame < sampleRate * seconds, a.isReadyForMoreMediaData {
            guard a.append(toneBuffer(startFrame: audioFrame, frames: audioChunk, format: audioFormat)) else {
                fail("\(name): audio append: \(writer.error.map { "\($0)" } ?? "?")")
            }
            audioFrame += audioChunk
            if audioFrame >= sampleRate * seconds { a.markAsFinished() }
            progressed = true
        }
        if !progressed { usleep(2_000) }
    }
    writer.endSession(atSourceTime: total)
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { fail("\(name): \(writer.error.map { "\($0)" } ?? "finishWriting")") }
}

// MARK: - Check

func check(_ name: String) async throws {
    let asset = AVURLAsset(url: outDir.appendingPathComponent(name))
    let duration = try await asset.load(.duration)
    var parts = ["\(name): \(String(format: "%.2f", duration.seconds)) s"]
    for track in try await asset.load(.tracks) {
        let formats = try await track.load(.formatDescriptions)
        for format in formats {
            let subtype = CMFormatDescriptionGetMediaSubType(format)
            let fourCC = String(bytes: withUnsafeBytes(of: subtype.bigEndian) { Array($0) }, encoding: .ascii) ?? "?"
            switch track.mediaType {
            case .video:
                let dims = CMVideoFormatDescriptionGetDimensions(format)
                let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String ?? "unset"
                let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String ?? "unset"
                let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
                parts.append("video \(fourCC) \(dims.width)x\(dims.height) transfer=\(transfer) primaries=\(primaries)" + (depth.map { " bits=\($0)" } ?? ""))
            case .audio:
                let channels = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mChannelsPerFrame ?? 0
                parts.append("audio \(fourCC) \(channels) ch")
            default:
                parts.append("\(track.mediaType.rawValue) \(fourCC)")
            }
        }
    }
    let locales = try await asset.load(.availableChapterLocales)
    let groups = try await asset.loadChapterMetadataGroups(withTitleLocale: locales.first ?? Locale(identifier: "en"), containingItemsWithCommonKeys: [.commonKeyTitle])
    parts.append("chapters=\(groups.count)")
    print(parts.joined(separator: " | "))
}

write("sdr-h264.mp4", hdr: false)
write("hdr10-hevc.mp4", hdr: true)
try await check("sdr-h264.mp4")
try await check("hdr10-hevc.mp4")
