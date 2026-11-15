import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import FlickCore
@testable import FlickUI

func solidPNG(red: UInt8, green: UInt8, blue: UInt8, side: Int = 4) -> Data {
    solidPNG(red: red, green: green, blue: blue, width: side, height: side)
}

func solidPNG(red: UInt8, green: UInt8, blue: UInt8, width: Int, height: Int) -> Data {
    let side = width
    var pixels = [UInt8]()
    for _ in 0..<(width * height) { pixels += [red, green, blue, 255] }
    let context = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let image = context.makeImage()!
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    return out as Data
}

private func rgb(_ hex: String) -> (r: Double, g: Double, b: Double) {
    let v = UInt32(hex.dropFirst(), radix: 16)!
    return (Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
}

@Test func paletteOfASolidRedImageIsDarkRedBaseAndRedAccent() throws {
    let p = try PaletteExtractor.palette(from: solidPNG(red: 220, green: 20, blue: 20))
    #expect(p.colors.count == 1)
    for hex in [p.base, p.accent] { #expect(hex.hasPrefix("#") && hex.count == 7 && hex == hex.lowercased()) }
    let b = rgb(p.base)
    let lum = (0.2126 * b.r + 0.7152 * b.g + 0.0722 * b.b) / 255
    #expect(abs(lum - 0.075) < 0.01)
    #expect(b.r > b.g && b.r > b.b)
    let a = rgb(p.accent)
    #expect(a.r > a.g && a.r > a.b)
}

@Test func paletteBaseOfBrightYellowIsDarkEnoughForWhiteText() throws {
    let p = try PaletteExtractor.palette(from: solidPNG(red: 250, green: 240, blue: 30, side: 16))
    let b = rgb(p.base)
    #expect((0.2126 * b.r + 0.7152 * b.g + 0.0722 * b.b) / 255 < 0.1)
}

@Test func paletteOfEmptyImageThrowsImgDecode() {
    do {
        _ = try PaletteExtractor.palette(from: Data())
        Issue.record("expected a throw")
    } catch let error as FlickError {
        #expect(error.code == FlickCode.imgDecode.id)
    } catch {
        Issue.record("wrong error \(error)")
    }
}

@Test func blurHashDecodesAndRejectsMalformed() {
    #expect(BlurHash.image("LEHV6nWB2yk8pyo0adR*.7kCMdnj") != nil)
    #expect(BlurHash.image("nope") == nil)
}

@Test func smallImagesAreScaledUpLikeTheDesktop() throws {
    let pixels = try PaletteExtractor.thumbnailPixels(solidPNG(red: 1, green: 2, blue: 3, side: 6))
    #expect(pixels.count == 48 * 48)
    #expect(PaletteExtractor.thumbnailSize(width: 12, height: 6) == (48, 24))
    #expect(PaletteExtractor.thumbnailSize(width: 1000, height: 10) == (48, 1))
}

private func expectImgDecode(_ body: () throws -> Void) {
    do { try body(); Issue.record("expected a throw") } catch let error as FlickError {
        #expect(error.code == FlickCode.imgDecode.id)
    } catch { Issue.record("wrong error \(error)") }
}

@Test func imageWithoutSizePropertiesIsRejected() {
    // Not an image at all: no size properties.
    expectImgDecode { _ = try PaletteExtractor.palette(from: Data("not an image, no header".utf8)) }
    #expect(ArtworkDecoder.decode(Data("not an image".utf8), maxPixels: 360) == nil)
}

@Test func absurdDimensionsAreRejectedBeforeDecoding() {
    let wide = solidPNG(red: 1, green: 1, blue: 1, width: 20000, height: 1)
    expectImgDecode { _ = try PaletteExtractor.palette(from: wide) }
    #expect(ArtworkDecoder.decode(wide, maxPixels: nil) == nil)
}

/// A black greyscale PNG of any size, built without drawing it (a few
/// hundred KB however large): what a decompression bomb looks like.
private func blackPNG(width: Int, height: Int) throws -> Data {
    func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffff_ffff
        for b in bytes {
            c ^= UInt32(b)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
        }
        return ~c
    }
    func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
    func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let typed = Array(type.utf8) + body
        return be(UInt32(body.count)) + typed + be(crc32(typed))
    }
    // Every row: filter byte 0 then zeros. zlib = header, raw deflate, Adler-32
    // (for n zero bytes: a = 1, b = n mod 65521).
    let raw = height * (width + 1)
    let deflated = try (Data(count: raw) as NSData).compressed(using: .zlib) as Data
    let zlib = [0x78, 0x9c] + [UInt8](deflated) + be(UInt32(raw % 65521) << 16 | 1)
    let ihdr = be(UInt32(width)) + be(UInt32(height)) + [8, 0, 0, 0, 0]
    return Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] + chunk("IHDR", ihdr) + chunk("IDAT", zlib) + chunk("IEND", []))
}

/// A square under the side limit can still be a gigabyte once decoded: the pixel count is capped too.
@Test func tooManyPixelsAreRejectedBeforeDecoding() throws {
    #expect(PaletteExtractor.acceptsSize(width: 7000, height: 7000))
    #expect(!PaletteExtractor.acceptsSize(width: 8000, height: 8000), "64 MP")
    #expect(!PaletteExtractor.acceptsSize(width: 16384, height: 16384))
    #expect(!PaletteExtractor.acceptsSize(width: 20000, height: 1))
    #expect(!PaletteExtractor.acceptsSize(width: 0, height: 10))
    let huge = try blackPNG(width: 8000, height: 8000)
    let source = CGImageSourceCreateWithData(huge as CFData, nil)
    let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
    #expect(properties?[kCGImagePropertyPixelWidth] as? Int == 8000, "the size reads without decoding anything")
    expectImgDecode { _ = try PaletteExtractor.palette(from: huge) }
    #expect(ArtworkDecoder.decode(huge, maxPixels: 360) == nil)
}

@Test func artworkIsDecodedBoundedByTheSizeBucket() {
    let big = solidPNG(red: 1, green: 1, blue: 1, width: 1000, height: 500)
    let image = ArtworkDecoder.decode(big, maxPixels: 360)
    #expect(image != nil && max(image!.width, image!.height) <= 360)
}
