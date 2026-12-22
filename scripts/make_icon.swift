#!/usr/bin/env swift
// Draws the RayFind app icon and writes Resources/AppIcon.icns.
// Usage: swift scripts/make_icon.swift [outputDir]
import AppKit

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("RayFind.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func drawIcon(pixelSize: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(pixelSize),
        pixelsHigh: Int(pixelSize),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: pixelSize / 1024, y: pixelSize / 1024)

    // Rounded square background with a deep blue gradient.
    let inset: CGFloat = 82
    let rect = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let shape = CGPath(roundedRect: rect, cornerWidth: 190, cornerHeight: 190, transform: nil)

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let colors = [
        CGColor(red: 0.05, green: 0.09, blue: 0.19, alpha: 1),
        CGColor(red: 0.07, green: 0.20, blue: 0.42, alpha: 1)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 860), end: CGPoint(x: 860, y: 140), options: [])
    ctx.restoreGState()

    ctx.addPath(shape)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.setLineWidth(6)
    ctx.strokePath()

    // Magnifying glass ring.
    let center = CGPoint(x: 452, y: 584)
    let ringRadius: CGFloat = 188
    ctx.setLineCap(.round)
    ctx.setLineWidth(74)
    ctx.setStrokeColor(CGColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 1))
    ctx.addArc(center: center, radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Handle.
    ctx.setLineWidth(88)
    ctx.setStrokeColor(CGColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 1))
    ctx.move(to: CGPoint(x: center.x + ringRadius * 0.72, y: center.y - ringRadius * 0.72))
    ctx.addLine(to: CGPoint(x: 792, y: 236))
    ctx.strokePath()

    // Light ray inside the lens.
    ctx.setLineWidth(30)
    ctx.setStrokeColor(CGColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.95))
    ctx.addArc(center: center, radius: 102, startAngle: .pi * 0.62, endAngle: .pi * 0.9, clockwise: false)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(String, CGFloat)] = [
    ("16x16", 16), ("16x16@2x", 32),
    ("32x32", 32), ("32x32@2x", 64),
    ("128x128", 128), ("128x128@2x", 256),
    ("256x256", 256), ("256x256@2x", 512),
    ("512x512", 512), ("512x512@2x", 1024)
]

for (name, pixels) in sizes {
    let rep = drawIcon(pixelSize: pixels)
    let png = rep.representation(using: .png, properties: [:])!
    try! png.write(to: iconset.appendingPathComponent("icon_\(name).png"))
}

let outputPath = outputDir + "/AppIcon.icns"
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", outputPath]
try! process.run()
process.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(process.terminationStatus == 0 ? "Icon written to \(outputPath)" : "iconutil failed")
