import CoreGraphics
import Foundation
import SpriteKit

/// Textures generated in code, once, at scene setup. Everything is drawn
/// symmetric about the x axis with the light (if any) coming from +x, so a
/// sprite rotated to point +x at the star is lit from the star.
@MainActor
enum Textures {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// Per-pixel generator. `shade(u, v)` gets coordinates in [-1, 1] (u
    /// right, v up) and returns straight (non-premultiplied) RGBA in 0…1.
    static func make(size: Int, _ shade: (Double, Double) -> (Double, Double, Double, Double)) -> SKTexture {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let inv = 2.0 / Double(size)
        for y in 0..<size {
            let v = 1 - (Double(y) + 0.5) * inv
            for x in 0..<size {
                let u = (Double(x) + 0.5) * inv - 1
                let (r, g, b, a) = shade(u, v)
                let alpha = min(max(a, 0), 1)
                let i = (y * size + x) * 4
                pixels[i] = UInt8((min(max(r, 0), 1) * alpha * 255).rounded())
                pixels[i + 1] = UInt8((min(max(g, 0), 1) * alpha * 255).rounded())
                pixels[i + 2] = UInt8((min(max(b, 0), 1) * alpha * 255).rounded())
                pixels[i + 3] = UInt8((alpha * 255).rounded())
            }
        }
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        guard let image else { return SKTexture() }
        return SKTexture(cgImage: image)
    }

    private static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A planet lit from +x: Lambert diffuse with a soft terminator, a faint
    /// ambient floor, limb darkening, and a thin bright scattering rim on the
    /// lit limb. The disc fills the texture; its edge is anti-aliased.
    static func litSphere(_ c: RGB, size: Int = 256) -> SKTexture {
        let edge = 1.5 * 2 / Double(size) // anti-alias width, in u units
        // Light slightly towards the viewer so a little more than half is lit.
        let lx = 0.96, lz = 0.28
        return make(size: size) { u, v in
            let r2 = u * u + v * v
            let r = r2.squareRoot()
            guard r < 1 else { return (0, 0, 0, 0) }
            let z = (1 - r2).squareRoot()
            let ndotl = u * lx + z * lz
            let diffuse = smoothstep(-0.12, 0.55, ndotl) * (0.35 + 0.65 * max(ndotl, 0))
            let limb = 0.75 + 0.25 * z
            let ambient = 0.035
            // Banding: a few soft latitude stripes give the sphere some form.
            let band = 1 + 0.06 * sin(v * 9.0 + 0.6 * sin(u * 3))
            let rim = pow(1 - z, 3) * max(0, u) * 0.55
            let k = (ambient + diffuse * limb) * band
            let alpha = min(1, (1 - r) / edge)
            return (c.r * k + rim * (0.6 + 0.4 * c.r), c.g * k + rim * (0.7 + 0.3 * c.g), c.b * k + rim, alpha)
        }
    }

    /// Ratio of halo sprite size to sphere size.
    static let haloScale = 1.5

    /// A thin atmospheric halo for a sphere of radius `1 / haloScale` of the
    /// texture: a glow hugging the limb, strongest on the lit (+x) side, with
    /// a faint wrap onto the night side. Drawn additively.
    static func halo(_ c: RGB, size: Int = 256) -> SKTexture {
        let rs = 1 / haloScale
        return make(size: size) { u, v in
            let r = (u * u + v * v).squareRoot()
            guard r < 1, r > rs * 0.9 else { return (0, 0, 0, 0) }
            let d = (r - rs) / rs // 0 at the limb
            let falloff = d < 0 ? smoothstep(-0.1, 0, d) : exp(-d / 0.07)
            let cosA = u / max(r, 1e-6)
            let lit = 0.18 + 0.82 * pow(max(0, (cosA + 0.35) / 1.35), 1.6)
            let a = falloff * lit * 0.75 * smoothstep(1, 0.92, r)
            return (0.55 + 0.45 * c.r, 0.6 + 0.4 * c.g, 0.7 + 0.3 * c.b, a)
        }
    }

    /// A round, soft glow: bright centre fading to nothing at the edge.
    static func glow(_ c: RGB, falloff: Double = 2.2, size: Int = 256) -> SKTexture {
        make(size: size) { u, v in
            let r = (u * u + v * v).squareRoot()
            guard r < 1 else { return (0, 0, 0, 0) }
            let a = pow(1 - r, falloff) * (1 - smoothstep(0.85, 1, r))
            return (c.r, c.g, c.b, a)
        }
    }

    /// The star's disc: hot white centre, limb darkening to warm gold.
    static func starDisc(_ c: RGB, size: Int = 128) -> SKTexture {
        let edge = 1.5 * 2 / Double(size)
        return make(size: size) { u, v in
            let r2 = u * u + v * v
            guard r2 < 1 else { return (0, 0, 0, 0) }
            let mu = (1 - r2).squareRoot()
            let k = 0.55 + 0.45 * mu
            let white = pow(mu, 0.6)
            return (min(1, c.r * k + 0.4 * white), min(1, c.g * k + 0.4 * white), min(1, c.b * k + 0.5 * white),
                    min(1, (1 - r2.squareRoot()) / edge))
        }
    }

    /// A horizontal line segment with a soft gaussian cross-section, for
    /// trails: stretched along x to the segment's length, y is its width.
    static func trailSegment() -> SKTexture {
        make(size: 32) { _, v in
            (1, 1, 1, exp(-(v * v) / 0.12))
        }
    }

    /// A tiny soft dot for background stars.
    static func dot() -> SKTexture {
        make(size: 16) { u, v in
            let r2 = u * u + v * v
            return (1, 1, 1, exp(-r2 / 0.18))
        }
    }
}
