#!/usr/bin/env swift
// Generates the placeholder app icon: near-black field, one luminous star,
// a thin elliptical orbit arc and a small body on it. Deterministic; no text.
//
//   swift scripts/make-icon.swift   (rewrites AppIcon-1024.png in the asset catalog)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let outPath = "Slingbase/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// noneSkipLast: opaque pixels, the PNG has no alpha channel (App Store requirement).
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(1) }
let s = CGFloat(size)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// Background: near-black with a faint cool radial lift around the star.
ctx.setFillColor(rgb(0.02, 0.02, 0.04))
ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
let star = CGPoint(x: s * 0.56, y: s * 0.5)
func glow(at c: CGPoint, radius: CGFloat, color: (CGFloat, CGFloat, CGFloat), alpha: CGFloat) {
    let g = CGGradient(colorsSpace: space, colors: [
        rgb(color.0, color.1, color.2, alpha), rgb(color.0, color.1, color.2, 0)] as CFArray,
        locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: radius, options: [])
}
glow(at: star, radius: s * 0.55, color: (0.25, 0.35, 0.8), alpha: 0.18)

// Orbit: ellipse with the star at one focus, tilted; drawn as an arc (gap at the lower left).
let a: CGFloat = s * 0.30, e: CGFloat = 0.35
let b = a * (1 - e * e).squareRoot()
let tilt: CGFloat = -0.5
func orbitPoint(_ t: CGFloat) -> CGPoint {
    // Parametric ellipse centred so the star sits on the focus.
    let x = a * cos(t) - a * e, y = b * sin(t)
    return CGPoint(x: star.x + x * cos(tilt) - y * sin(tilt),
                   y: star.y + x * sin(tilt) + y * cos(tilt))
}
ctx.setStrokeColor(rgb(0.62, 0.72, 1.0, 0.75))
ctx.setLineWidth(s * 0.007)
ctx.setLineCap(.round)
let start: CGFloat = 0.9, end: CGFloat = 2 * .pi - 0.35
ctx.beginPath()
ctx.move(to: orbitPoint(start))
var t = start
while t <= end { ctx.addLine(to: orbitPoint(t)); t += 0.01 }
ctx.strokePath()

// Small body on the orbit.
let body = orbitPoint(5.2)
glow(at: body, radius: s * 0.05, color: (0.6, 0.8, 1.0), alpha: 0.5)
ctx.setFillColor(rgb(0.85, 0.93, 1.0))
ctx.fillEllipse(in: CGRect(x: body.x - s * 0.017, y: body.y - s * 0.017, width: s * 0.034, height: s * 0.034))

// Star: wide warm glow, tight bright halo, white-hot core.
glow(at: star, radius: s * 0.30, color: (1.0, 0.75, 0.35), alpha: 0.55)
glow(at: star, radius: s * 0.12, color: (1.0, 0.92, 0.7), alpha: 0.9)
ctx.setFillColor(rgb(1.0, 0.98, 0.92))
ctx.fillEllipse(in: CGRect(x: star.x - s * 0.04, y: star.y - s * 0.04, width: s * 0.08, height: s * 0.08))

guard let image = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL,
                                                 UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("wrote \(outPath)")
