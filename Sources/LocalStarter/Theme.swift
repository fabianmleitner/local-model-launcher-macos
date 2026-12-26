import AppKit

@available(macOS 26.0, *)
final class PassthroughGlassView: NSGlassEffectView {
    /// Background-only glass: mouse events fall through to the control/panel above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PassthroughBackgroundView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
enum Theme {
    static let background = NSColor.black
    static let logBackground = NSColor.black.withAlphaComponent(0.32)
    static let surface = NSColor.white.withAlphaComponent(0.07)
    static let stroke = NSColor.white.withAlphaComponent(0.09)
    static let separator = NSColor.white.withAlphaComponent(0.08)
    static let primaryText = NSColor.white.withAlphaComponent(0.94)
    static let secondaryText = NSColor.white.withAlphaComponent(0.58)
    static let running = NSColor(calibratedRed: 0.32, green: 0.85, blue: 0.52, alpha: 1)
    static let loading = NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.28, alpha: 1)
    static let error = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.38, alpha: 1)
    static let stopped = NSColor.white.withAlphaComponent(0.30)

    static let windowWidth: CGFloat = 560
    static let horizontalPadding: CGFloat = 20
    static let headerHeight: CGFloat = 80
    static let controlHeight: CGFloat = 48
    static let statusHeight: CGFloat = 40
    static let logHeight: CGFloat = 188
    static let playButtonSize: CGFloat = 48
    static let headerSpacing: CGFloat = 16
    static let selectorWidth = windowWidth - horizontalPadding * 2 - playButtonSize - headerSpacing

    static let primaryFont = NSFont.systemFont(ofSize: 13)
    static let captionFont = NSFont.systemFont(ofSize: 11)

    /// True on macOS 26 and newer, where Apple's Liquid Glass APIs are available.
    static var usesLiquidGlass: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOCALSTARTER_FORCE_LEGACY_UI"] == "1" {
            return false
        }
        #endif
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// Root backdrop for the tray popover content. Slightly translucent on
    /// Liquid Glass so the popover material shows through.
    static var contentBackground: NSColor {
        usesLiquidGlass ? NSColor.black.withAlphaComponent(0.30) : NSColor.black
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func label(
        _ string: String = "",
        font: NSFont,
        color: NSColor,
        lines: Int = 1,
        selectable: Bool = false
    ) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = font
        label.textColor = color
        label.maximumNumberOfLines = lines
        label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        label.usesSingleLineMode = lines == 1
        label.isSelectable = selectable
        label.isEditable = false
        label.isBordered = false
        label.drawsBackground = false
        return label
    }

    static func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    static func separatorView() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = separator.cgColor
        return view
    }

    /// Creates a Liquid Glass surface on macOS 26+ and a rounded translucent
    /// fallback surface on older systems. The returned view ignores mouse events.
    static func makeGlassBackground(
        cornerRadius: CGFloat,
        tint: NSColor?,
        interactive: Bool,
        fallbackColor: NSColor,
        borderColor: NSColor? = nil
    ) -> NSView {
        if usesLiquidGlass, #available(macOS 26.0, *) {
            let glass = PassthroughGlassView()
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            glass.tintColor = tint
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            let filler = PassthroughBackgroundView(frame: glass.bounds)
            filler.autoresizingMask = [.width, .height]
            glass.contentView = filler
            return glass
        }

        let fallback = PassthroughBackgroundView()
        fallback.wantsLayer = true
        fallback.layer?.backgroundColor = fallbackColor.cgColor
        fallback.layer?.cornerRadius = cornerRadius
        fallback.layer?.cornerCurve = .continuous
        if let borderColor {
            fallback.layer?.borderColor = borderColor.cgColor
            fallback.layer?.borderWidth = 1
        }
        return fallback
    }

    static func updateGlassTint(_ backgroundView: NSView, tint: NSColor?, fallbackColor: NSColor) {
        if #available(macOS 26.0, *), let glass = backgroundView as? PassthroughGlassView {
            glass.tintColor = tint
        } else {
            backgroundView.layer?.backgroundColor = fallbackColor.cgColor
        }
    }
}
