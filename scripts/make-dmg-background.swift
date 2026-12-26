#!/usr/bin/env swift
// Renders the styled DMG background (1x and 2x Retina) used by appdmg.
// Usage: swift scripts/make-dmg-background.swift
import AppKit

let logicalWidth: CGFloat = 640
let logicalHeight: CGFloat = 420

func render(scale: Int, to url: URL) throws {
    let pixelWidth = Int(logicalWidth) * scale
    let pixelHeight = Int(logicalHeight) * scale
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { fatalError("Could not allocate bitmap") }
    rep.size = NSSize(width: logicalWidth, height: logicalHeight)

    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("No context") }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high

    let W = logicalWidth
    let H = logicalHeight
    func rect(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        NSRect(x: x, y: H - top - height, width: width, height: height)
    }
    func point(x: CGFloat, top: CGFloat) -> NSPoint {
        NSPoint(x: x, y: H - top)
    }

    // Deep navy-to-black backdrop.
    let full = NSRect(x: 0, y: 0, width: W, height: H)
    let background = NSGradient(
        starting: NSColor(calibratedRed: 0.115, green: 0.135, blue: 0.185, alpha: 1),
        ending: NSColor(calibratedRed: 0.025, green: 0.030, blue: 0.045, alpha: 1)
    )
    background?.draw(in: full, angle: -62)

    // Soft cyan / blue ambient glows.
    func glow(centerX: CGFloat, centerTop: CGFloat, radius: CGFloat, color: NSColor) {
        let path = NSBezierPath(ovalIn: rect(x: centerX - radius, top: centerTop - radius, width: radius * 2, height: radius * 2))
        let gradient = NSGradient(colors: [color, color.withAlphaComponent(0)])
        gradient?.draw(in: path, relativeCenterPosition: .zero)
    }
    glow(centerX: 480, centerTop: 185, radius: 230, color: NSColor(calibratedRed: 0.15, green: 0.85, blue: 0.96, alpha: 0.18))
    glow(centerX: 150, centerTop: 190, radius: 210, color: NSColor(calibratedRed: 0.25, green: 0.45, blue: 1.0, alpha: 0.14))

    // Subtle top highlight and bottom vignette.
    let topSheen = NSGradient(
        starting: NSColor.white.withAlphaComponent(0.055),
        ending: NSColor.white.withAlphaComponent(0)
    )
    topSheen?.draw(in: rect(x: 0, top: 0, width: W, height: 150), angle: -90)
    let bottomShade = NSGradient(
        starting: NSColor.black.withAlphaComponent(0),
        ending: NSColor.black.withAlphaComponent(0.28)
    )
    bottomShade?.draw(in: rect(x: 0, top: H - 120, width: W, height: 120), angle: -90)

    // Glass tiles behind the app icon and the Applications link.
    let iconCenters: [(CGFloat, CGFloat)] = [(170, 186), (470, 186)]
    let tileSize: CGFloat = 148
    for (cx, cy) in iconCenters {
        let tile = rect(x: cx - tileSize / 2, top: cy - tileSize / 2, width: tileSize, height: tileSize)
        let tilePath = NSBezierPath(roundedRect: tile, xRadius: 36, yRadius: 36)
        NSColor.white.withAlphaComponent(0.05).setFill()
        tilePath.fill()
        NSColor.white.withAlphaComponent(0.10).setStroke()
        tilePath.lineWidth = 1
        tilePath.stroke()

        // Soft top inner highlight.
        let highlight = NSBezierPath(
            roundedRect: tile.insetBy(dx: 6, dy: 6),
            xRadius: 30,
            yRadius: 30
        )
        NSColor.white.withAlphaComponent(0.035).setStroke()
        highlight.lineWidth = 1
        highlight.stroke()
    }

    // Drag arrow between the two tiles.
    let arrowColor = NSColor(calibratedRed: 0.20, green: 0.82, blue: 0.95, alpha: 0.9)
    let arrowGlow = NSBezierPath()
    arrowGlow.move(to: point(x: 270, top: 186))
    arrowGlow.line(to: point(x: 362, top: 186))
    arrowGlow.lineWidth = 9
    arrowGlow.lineCapStyle = .round
    arrowColor.withAlphaComponent(0.18).setStroke()
    arrowGlow.stroke()

    let arrow = NSBezierPath()
    arrow.move(to: point(x: 272, top: 186))
    arrow.line(to: point(x: 358, top: 186))
    arrow.lineWidth = 3
    arrow.lineCapStyle = .round
    arrowColor.setStroke()
    arrow.stroke()

    let head = NSBezierPath()
    head.move(to: point(x: 370, top: 186))
    head.line(to: point(x: 351, top: 175))
    head.line(to: point(x: 351, top: 197))
    head.close()
    arrowColor.setFill()
    head.fill()

    // Title.
    let titleParagraph = NSMutableParagraphStyle()
    titleParagraph.alignment = .center
    let titleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 31, weight: .bold),
        .foregroundColor: NSColor.white.withAlphaComponent(0.96),
        .paragraphStyle: titleParagraph,
        .kern: -0.4,
    ]
    ("Local Model Launcher" as NSString).draw(
        in: rect(x: 0, top: 34, width: W, height: 42),
        withAttributes: titleAttributes
    )

    // Subtitle.
    let subtitleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.56),
        .paragraphStyle: titleParagraph,
    ]
    ("Local LLMs for OpenCode" as NSString).draw(
        in: rect(x: 0, top: 78, width: W, height: 20),
        withAttributes: subtitleAttributes
    )

    // Cyan accent pill under the subtitle.
    let pill = NSBezierPath(roundedRect: rect(x: W / 2 - 18, top: 106, width: 36, height: 3), xRadius: 1.5, yRadius: 1.5)
    arrowColor.withAlphaComponent(0.8).setFill()
    pill.fill()

    // Bottom instruction.
    let hintAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.62),
        .paragraphStyle: titleParagraph,
    ]
    ("Drag Local Model Launcher into Applications to install" as NSString).draw(
        in: rect(x: 0, top: 374, width: W, height: 20),
        withAttributes: hintAttributes
    )

    // Thin inner frame.
    NSColor.white.withAlphaComponent(0.06).setStroke()
    let frame = NSBezierPath(roundedRect: full.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
    frame.lineWidth = 1
    frame.stroke()

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode PNG")
    }
    try data.write(to: url)
}

let resources = URL(fileURLWithPath: "Resources")
try render(scale: 1, to: resources.appendingPathComponent("dmg-background.png"))
try render(scale: 2, to: resources.appendingPathComponent("dmg-background@2x.png"))
print("Wrote Resources/dmg-background.png and Resources/dmg-background@2x.png")
