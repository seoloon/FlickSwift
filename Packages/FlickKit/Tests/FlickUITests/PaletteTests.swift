import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import FlickCore
@testable import FlickUI

func solidPNG(red: UInt8, green: UInt8, blue: UInt8, side: Int = 4) -> Data {
    var pixels = [UInt8]()
    for _ in 0..<(side * side) { pixels += [red, green, blue, 255] }
    let context = CGContext(
        data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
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
