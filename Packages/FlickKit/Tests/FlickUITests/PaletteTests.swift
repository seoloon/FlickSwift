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

@Test func artworkIsDecodedBoundedByTheSizeBucket() {
    let big = solidPNG(red: 1, green: 1, blue: 1, width: 1000, height: 500)
    let image = ArtworkDecoder.decode(big, maxPixels: 360)
    #expect(image != nil && max(image!.width, image!.height) <= 360)
}
