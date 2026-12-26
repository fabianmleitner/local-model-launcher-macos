import AppKit

/// The LocalStarter mark: an open folder with an arrow launching out of it.
/// Drawn as vector paths in a normalized 100×100 (top-down) coordinate space.
@MainActor
enum BrandGlyph {
    static func draw(in rect: NSRect, color: NSColor) {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return }
        let originX = rect.midX - side / 2
        let originY = rect.midY - side / 2

        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: originX + x / 100 * side, y: originY + (100 - y) / 100 * side)
        }

        color.setStroke()
        color.setFill()

        // Folder outline with tab, open at the top-right where the arrow exits.
        let strokeWidth = side * 0.095
        let folder = NSBezierPath()
        folder.lineWidth = strokeWidth
        folder.lineCapStyle = .round
        folder.lineJoinStyle = .round
        folder.move(to: point(51, 29.5))
        folder.line(to: point(40, 29.5))
        folder.line(to: point(32, 17.5))
        folder.line(to: point(18, 17.5))
        folder.curve(to: point(7.5, 28), controlPoint1: point(11.2, 17.5), controlPoint2: point(7.5, 21.5))
        folder.line(to: point(7.5, 83))
        folder.curve(to: point(18.5, 94), controlPoint1: point(7.5, 89), controlPoint2: point(12, 94))
        folder.line(to: point(80.5, 94))
        folder.curve(to: point(91.5, 83), controlPoint1: point(87, 94), controlPoint2: point(91.5, 89))
        folder.line(to: point(91.5, 52))
        folder.stroke()

        // Launch arrow: arrowhead at the top-right with a tapering shaft from the folder.
        let arrow = NSBezierPath()
        arrow.lineWidth = side * 0.018
        arrow.lineJoinStyle = .round
        arrow.lineCapStyle = .round
        arrow.move(to: point(98, 3))
        arrow.line(to: point(66, 15))
        arrow.line(to: point(77, 24))
        arrow.line(to: point(40.5, 75.5))
        arrow.line(to: point(88.6, 36.8))
        arrow.line(to: point(98, 49))
        arrow.close()
        arrow.fill()
        arrow.stroke()
    }

    @MainActor
    static func image(size: CGFloat, color: NSColor = .black) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            BrandGlyph.draw(in: rect, color: color)
            return true
        }
        return image
    }

    /// Template image for the menu bar status item.
    static func trayImage(pointSize: CGFloat = 13.6) -> NSImage {
        let image = BrandGlyph.image(size: pointSize, color: .black)
        image.isTemplate = true
        return image
    }
}
