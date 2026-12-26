#!/usr/bin/env swift
// Renders Resources/AppIconSource.png into a macOS .iconset directory.
// Usage: swift scripts/make-icon.swift [source.png] [output.iconset]
// The app icon uses the supplied artwork; the tray icon is rendered separately
// from BrandGlyph.swift.
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
let sourceURL = URL(fileURLWithPath: arguments.count > 0 ? arguments[0] : "Resources/AppIconSource.png")
let outputDirectory = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "Resources/AppIcon.iconset")

guard let sourceImage = NSImage(contentsOf: sourceURL) else {
    fputs("Could not load \(sourceURL.path)\n", stderr)
    exit(1)
}
sourceImage.size = NSSize(width: 1024, height: 1024)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let entries: [(pixels: Int, name: String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

func renderIcon(pixels: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high

    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: pixels, height: pixels).fill()

    let target = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    sourceImage.draw(
        in: target,
        from: NSRect(x: 0, y: 0, width: sourceImage.size.width, height: sourceImage.size.height),
        operation: .sourceOver,
        fraction: 1.0,
        respectFlipped: false,
        hints: [.interpolation: NSImageInterpolation.high.rawValue]
    )

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for entry in entries {
    guard let data = renderIcon(pixels: entry.pixels) else {
        fputs("Could not render \(entry.name)\n", stderr)
        exit(1)
    }
    try data.write(to: outputDirectory.appendingPathComponent(entry.name))
}
print("Wrote iconset to \(outputDirectory.path)")
