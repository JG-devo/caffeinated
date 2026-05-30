#!/usr/bin/env swift
import AppKit

// Generates AppIcon.icns: a coffee cup glyph on a warm rounded-square.
// Run from the project root:  swift Tools/make-icon.swift

let symbolName = "cup.and.saucer.fill"
let iconsetDir = "AppIcon.iconset"
let outputIcns = "AppIcon.icns"

// (filename, pixel size) — the names macOS expects inside an .iconset.
let variants: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

/// Returns an NSImage tinted to a solid colour (treats the source as a mask).
func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    let result = NSImage(size: image.size)
    result.lockFocus()
    color.set()
    let rect = NSRect(origin: .zero, size: image.size)
    image.draw(in: rect)
    rect.fill(using: .sourceAtop)
    result.unlockFocus()
    return result
}

func renderPNG(px: Int) -> Data {
    let size = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fatalError("Could not create bitmap rep") }
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Rounded-square background with a warm coffee gradient.
    let inset = size * 0.06
    let bgRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = bgRect.width * 0.225
    let path = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.46, green: 0.31, blue: 0.20, alpha: 1.0), // top: latte brown
        NSColor(calibratedRed: 0.29, green: 0.18, blue: 0.11, alpha: 1.0), // bottom: espresso
    ])
    path.addClip()
    gradient?.draw(in: bgRect, angle: -90)

    // Coffee cup glyph, centred, in cream white.
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.46, weight: .regular)
    if let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let glyph = tinted(base, NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.92, alpha: 1.0))
        let gs = glyph.size
        let drawRect = NSRect(
            x: (size - gs.width) / 2,
            y: (size - gs.height) / 2,
            width: gs.width, height: gs.height
        )
        glyph.draw(in: drawRect)
    }

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode PNG")
    }
    return data
}

let fm = FileManager.default
try? fm.removeItem(atPath: iconsetDir)
try! fm.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

for variant in variants {
    let data = renderPNG(px: variant.px)
    try! data.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(variant.name)"))
}

// Pack the iconset into a single .icns.
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir, "-o", outputIcns]
try! proc.run()
proc.waitUntilExit()

try? fm.removeItem(atPath: iconsetDir)
print(proc.terminationStatus == 0 ? "Wrote \(outputIcns)" : "iconutil failed")
