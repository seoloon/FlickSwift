import Foundation
import CoreGraphics
import ImageIO
import FlickCore

/// Colours for the adaptive background, extracted from a tiny rendition.
public struct Palette: Sendable, Hashable {
    /// Dominant colours, most prominent first, as `#rrggbb`.
    public let colors: [String]
    /// A dark, desaturated tone safe behind white text.
    public let base: String
    /// A brighter accent derived from the most saturated cluster.
    public let accent: String
}

/// Port of `palette` / `kmeans` / `saturation` / `tone` in `DESK/app/src/images.rs`.
public enum PaletteExtractor {
    typealias RGB = SIMD3<Float>

    /// The side the artwork is reduced to before clustering.
    private static let side = 48

    public static func palette(from data: Data) throws -> Palette {
        let pixels = try thumbnailPixels(data)
        let clusters = kmeans(pixels, k: 5, iterations: 8)
        let dominant = clusters.first?.centroid ?? RGB(20, 20, 24)
        // Rust `max_by` keeps the last of equal maxima.
        var accentSource = dominant
        var best = -Float.infinity
        for cluster in clusters {
            let s = saturation(cluster.centroid)
            if s >= best { best = s; accentSource = cluster.centroid }
        }
        return Palette(
            colors: clusters.map { hex($0.centroid) },
            base: hex(tone(dominant, luminance: 0.075, saturation: 0.45)),
            accent: hex(tone(accentSource, luminance: 0.55, saturation: 0.85))
        )
    }

    private static func undecodable(_ detail: String) -> FlickError {
        .other(FlickCode.imgDecode.tag("A picture could not be read (\(detail))."))
    }

    /// The picture reduced to at most 48×48 (aspect kept, never enlarged), as RGB.
    private static func thumbnailPixels(_ data: Data) throws -> [RGB] {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw undecodable("unrecognised format")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let image: CGImage?
        if max(width, height) > side {
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image, image.width > 0, image.height > 0 else { throw undecodable("empty picture") }
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw undecodable("unsupported colour format") }
        return (0..<(w * h)).map { RGB(Float(bytes[$0 * 4]), Float(bytes[$0 * 4 + 1]), Float(bytes[$0 * 4 + 2])) }
    }

    private static func hex(_ c: RGB) -> String {
        func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v))) }
        return String(format: "#%02x%02x%02x", byte(c.x), byte(c.y), byte(c.z))
    }

    static func saturation(_ c: RGB) -> Float {
        let maxV = max(c.x, c.y, c.z)
        let minV = min(c.x, c.y, c.z)
        return maxV <= 0 ? 0 : (maxV - minV) / maxV
    }

    /// Rescales a colour to a target luminance and saturation factor so text
    /// contrast is guaranteed regardless of artwork.
    static func tone(_ c: RGB, luminance: Float, saturation sat: Float) -> RGB {
        let l = (0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z) / 255
        let grey = l * 255
        let scale: Float = l > 0.001 ? luminance / l : 1
        func channel(_ v: Float) -> Float { min(255, max(0, (grey + (v - grey) * sat) * scale)) }
        return RGB(channel(c.x), channel(c.y), channel(c.z))
    }

    private static func dist(_ a: RGB, _ b: RGB) -> Float {
        let d = a - b
        return d.x * d.x + d.y * d.y + d.z * d.z
    }

    /// Tiny deterministic k-means; clusters sorted by population (stable).
    static func kmeans(_ pixels: [RGB], k: Int, iterations: Int) -> [(centroid: RGB, count: Int)] {
        guard !pixels.isEmpty else { return [] }
        var centroids = (0..<k).map { pixels[$0 * pixels.count / k] }
        var assignment = [Int](repeating: -1, count: pixels.count)
        var counts = [Int](repeating: 0, count: k)
        for _ in 0..<iterations {
            var changed = false
            for (i, p) in pixels.enumerated() {
                var nearest = 0
                var nearestDistance = dist(p, centroids[0])
                for c in 1..<k {
                    let d = dist(p, centroids[c])
                    if d < nearestDistance { nearest = c; nearestDistance = d }
                }
                if assignment[i] != nearest { changed = true }
                assignment[i] = nearest
            }
            // Converged: another pass would compute the same centroids.
            if !changed { break }
            var sums = [RGB](repeating: .zero, count: k)
            counts = [Int](repeating: 0, count: k)
            for (p, c) in zip(pixels, assignment) {
                sums[c] += p
                counts[c] += 1
            }
            for c in 0..<k where counts[c] > 0 { centroids[c] = sums[c] / Float(counts[c]) }
        }
        counts = [Int](repeating: 0, count: k)
        for c in assignment { counts[c] += 1 }
        let kept = (0..<k).filter { counts[$0] > 0 }
        return kept.sorted { counts[$0] != counts[$1] ? counts[$0] > counts[$1] : $0 < $1 }
            .map { (centroids[$0], counts[$0]) }
    }
}
