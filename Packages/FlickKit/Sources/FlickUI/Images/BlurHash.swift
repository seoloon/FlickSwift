import Foundation
import CoreGraphics
import Synchronization

/// Minimal BlurHash decoder (https://blurha.sh) for instant placeholders.
enum BlurHash {
    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~".utf8)

    private static func decode83(_ s: ArraySlice<UInt8>) -> Int? {
        var value = 0
        for ch in s {
            guard let i = alphabet.firstIndex(of: ch) else { return nil }
            value = value * 83 + i
        }
        return value
    }

    private static func srgbToLinear(_ v: Int) -> Float {
        let x = Float(v) / 255
        return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4)
    }

    private static func linearToSRGB(_ v: Float) -> UInt8 {
        let x = max(0, min(1, v))
        let s = x <= 0.0031308 ? x * 12.92 : 1.055 * powf(x, 1 / 2.4) - 0.055
        return UInt8(s * 255 + 0.5)
    }

    private static func signPow(_ v: Float, _ e: Float) -> Float { copysignf(powf(abs(v), e), v) }

    private static let memo = Mutex<[String: CGImage]>([:])

    /// Decoded once per hash; the memo is bounded.
    static func cachedImage(_ hash: String) -> CGImage? {
        if let hit = memo.withLock({ $0[hash] }) { return hit }
        guard let made = image(hash) else { return nil }
        memo.withLock { if $0.count >= 256 { $0.removeAll() }; $0[hash] = made }
        return made
    }

    /// A `width`×`height` image, or nil when the hash is malformed.
    static func image(_ hash: String, width: Int = 32, height: Int = 32) -> CGImage? {
        let bytes = Array(hash.utf8)
        guard bytes.count >= 6, let sizeFlag = decode83(bytes[0..<1]) else { return nil }
        let nx = sizeFlag % 9 + 1, ny = sizeFlag / 9 + 1
        guard bytes.count == 4 + 2 * nx * ny, let quant = decode83(bytes[1..<2]), let dc = decode83(bytes[2..<6]) else { return nil }
        let maxAC = Float(quant + 1) / 166
        var colors: [SIMD3<Float>] = [SIMD3(srgbToLinear(dc >> 16), srgbToLinear((dc >> 8) & 255), srgbToLinear(dc & 255))]
        for i in 1..<(nx * ny) {
            guard let v = decode83(bytes[(4 + i * 2)..<(6 + i * 2)]) else { return nil }
            let q = [v / (19 * 19), (v / 19) % 19, v % 19].map { signPow((Float($0) - 9) / 9, 2) * maxAC }
            colors.append(SIMD3(q[0], q[1], q[2]))
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var c = SIMD3<Float>.zero
                for j in 0..<ny {
                    for i in 0..<nx {
                        let basis = cosf(Float.pi * Float(x) * Float(i) / Float(width)) * cosf(Float.pi * Float(y) * Float(j) / Float(height))
                        c += colors[i + j * nx] * basis
                    }
                }
                let o = (y * width + x) * 4
                pixels[o] = linearToSRGB(c.x)
                pixels[o + 1] = linearToSRGB(c.y)
                pixels[o + 2] = linearToSRGB(c.z)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
