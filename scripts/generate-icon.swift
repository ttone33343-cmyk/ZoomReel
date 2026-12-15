import AppKit
import CoreGraphics
import Foundation

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

let inset: CGFloat = 96
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = 188
let squircle = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Outer shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(red: 0.05, green: 0.09, blue: 0.09, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// Midnight Emerald metallic gradient
let bgColors = [
    CGColor(red: 0.07, green: 0.22, blue: 0.19, alpha: 1),
    CGColor(red: 0.04, green: 0.11, blue: 0.11, alpha: 1),
    CGColor(red: 0.02, green: 0.05, blue: 0.06, alpha: 1)
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.52, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: cardRect.minX, y: cardRect.maxY), end: CGPoint(x: cardRect.maxX, y: cardRect.minY), options: [])

// Soft emerald bloom
let center = CGPoint(x: size / 2, y: size / 2)
let bloomColors = [
    CGColor(red: 0.28, green: 0.96, blue: 0.72, alpha: 0.34),
    CGColor(red: 0.16, green: 0.78, blue: 0.62, alpha: 0.09),
    CGColor(red: 0, green: 0, blue: 0, alpha: 0)
] as CFArray
let bloom = CGGradient(colorsSpace: colorSpace, colors: bloomColors, locations: [0.0, 0.48, 1.0])!
ctx.drawRadialGradient(bloom, startCenter: center, startRadius: 30, endCenter: center, endRadius: 380, options: [])

// Framed dark studio window card inside squircle
let frameW: CGFloat = 580
let frameH: CGFloat = 380
let frameRect = CGRect(x: center.x - frameW / 2, y: center.y - frameH / 2, width: frameW, height: frameH)
let framePath = CGPath(roundedRect: frameRect, cornerWidth: 44, cornerHeight: 44, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
ctx.addPath(framePath)
ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.06, alpha: 0.96))
ctx.fillPath()
ctx.restoreGState()

ctx.addPath(framePath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.setLineWidth(4)
ctx.strokePath()

// Subtle 3 macOS traffic dots at top-left of inner window
let dotY = frameRect.maxY - 34
let dotColors: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.37, 0.34), (1.0, 0.74, 0.18), (0.16, 0.79, 0.25)]
for (i, rgb) in dotColors.enumerated() {
    ctx.setFillColor(CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.85))
    ctx.fillEllipse(in: CGRect(x: frameRect.minX + 36 + CGFloat(i) * 26, y: dotY - 7, width: 14, height: 14))
}

// Crisp zoom-focus viewfinder rings centered in the frame
let lensCenter = CGPoint(x: center.x, y: center.y - 12)

// Outer ripple ring
ctx.setStrokeColor(CGColor(red: 0.42, green: 0.96, blue: 0.74, alpha: 0.32))
ctx.setLineWidth(10)
ctx.strokeEllipse(in: CGRect(x: lensCenter.x - 116, y: lensCenter.y - 116, width: 232, height: 232))

// Main emerald focus ring
ctx.setStrokeColor(CGColor(red: 0.42, green: 0.96, blue: 0.74, alpha: 0.95))
ctx.setLineWidth(16)
ctx.strokeEllipse(in: CGRect(x: lensCenter.x - 76, y: lensCenter.y - 76, width: 152, height: 152))

// Inner glowing record core dot
let coreGlow = CGGradient(colorsSpace: colorSpace, colors: [
    CGColor(red: 0.42, green: 0.98, blue: 0.76, alpha: 0.8),
    CGColor(red: 0.42, green: 0.98, blue: 0.76, alpha: 0)
] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(coreGlow, startCenter: lensCenter, startRadius: 8, endCenter: lensCenter, endRadius: 60, options: [])

ctx.setFillColor(CGColor(red: 0.50, green: 1.0, blue: 0.80, alpha: 1))
ctx.fillEllipse(in: CGRect(x: lensCenter.x - 28, y: lensCenter.y - 28, width: 56, height: 56))

// Subtle camera viewfinder corner ticks around lens
let tickOffset: CGFloat = 138
let tickLen: CGFloat = 34
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.48))
ctx.setLineWidth(8)
ctx.setLineCap(.round)
let corners: [(CGFloat, CGFloat)] = [(-1, 1), (1, 1), (-1, -1), (1, -1)]
for (sx, sy) in corners {
    let cx = lensCenter.x + sx * tickOffset
    let cy = lensCenter.y + sy * tickOffset
    ctx.move(to: CGPoint(x: cx - sx * tickLen, y: cy))
    ctx.addLine(to: CGPoint(x: cx, y: cy))
    ctx.addLine(to: CGPoint(x: cx, y: cy - sy * tickLen))
    ctx.strokePath()
}

ctx.restoreGState()

ctx.addPath(squircle)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(4)
ctx.strokePath()

guard let cgImage = ctx.makeImage() else { exit(1) }
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: outPath))
print("Generated ZoomReel icon PNG: \(outPath)")
