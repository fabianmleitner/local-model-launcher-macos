import AppKit
import CoreText
import LocalStarterCore

@MainActor
final class MainContentView: NSView {
    let app: AppModel

    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?

    private let selectorButton = ModelSelectorButton()
    private let playButton = PlayButton(frame: .zero)
    private let statusDot = NSView()
    private let statusLabel = Theme.label(
        "",
        font: NSFont.systemFont(ofSize: 12),
        color: Theme.secondaryText
    )
    private let headerSeparator = Theme.separatorView()
    private let panelSeparator = Theme.separatorView()
    private let logContainer = NSView()
    private let integrationContainer = NSView()
    private let logCardBackground: NSView
    private let integrationCardBackground: NSView
    private let openCodePanel: OpenCodePanelView
    private let logScrollView = NSScrollView()
    private let logTextView = NSTextView()

    private var copyButton: NSButton!
    private var integrationButton: NSButton!
    private var logButton: NSButton!
    private var settingsButton: NSButton!
    private var quitButton: NSButton!

    private var presentingAlertID: String?
    private var copyResetWorkItem: DispatchWorkItem?

    init(app: AppModel) {
        self.app = app
        self.openCodePanel = OpenCodePanelView(app: app)
        self.logCardBackground = Theme.makeGlassBackground(
            cornerRadius: 18,
            tint: NSColor.black.withAlphaComponent(0.22),
            interactive: false,
            fallbackColor: Theme.logBackground,
            borderColor: Theme.stroke
        )
        self.integrationCardBackground = Theme.makeGlassBackground(
            cornerRadius: 18,
            tint: NSColor.black.withAlphaComponent(0.22),
            interactive: false,
            fallbackColor: Theme.logBackground,
            borderColor: Theme.stroke
        )
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.windowWidth, height: Self.contentHeight(panelVisible: false)))
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func contentHeight(panelVisible: Bool) -> CGFloat {
        Theme.headerHeight + 1 + Theme.statusHeight + (panelVisible ? 1 + Theme.logHeight : 0)
    }

    var preferredContentHeight: CGFloat {
        Self.contentHeight(panelVisible: app.bottomPanel != .none)
    }

    override var isOpaque: Bool { true }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = Theme.contentBackground.cgColor

        selectorButton.onSelectModel = { [weak self] id in
            guard let self, let model = self.app.models.first(where: { $0.id == id }) else { return }
            self.app.select(model)
        }
        selectorButton.onAddFolder = { [weak self] in
            self?.app.presentAddFolderPanel()
        }
        selectorButton.onRescan = { [weak self] in
            self?.app.rescan()
        }

        playButton.target = self
        playButton.action = #selector(playPressed)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.layer?.backgroundColor = Theme.stopped.cgColor

        statusLabel.cell?.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyButton = makeIconButton(
            symbol: "doc.on.doc",
            pointSize: 11,
            weight: .medium,
            action: #selector(copyPressed)
        )
        copyButton.toolTip = L10n.t("Copy API address", "API-Adresse kopieren")
        copyButton.setAccessibilityLabel(L10n.t("Copy API address", "API-Adresse kopieren"))
        copyButton.isHidden = true

        integrationButton = NSButton()
        integrationButton.isBordered = false
        integrationButton.title = ""
        integrationButton.setButtonType(.momentaryChange)
        integrationButton.focusRingType = .none
        integrationButton.target = self
        integrationButton.action = #selector(integrationPressed)
        integrationButton.imagePosition = .imageLeft
        integrationButton.imageHugsTitle = true
        integrationButton.toolTip = L10n.t(
            "Show base URL, model ID and OpenCode configuration",
            "Base-URL, Modell-ID und OpenCode-Konfiguration anzeigen"
        )
        integrationButton.setAccessibilityLabel(L10n.t(
            "Show OpenCode integration details",
            "OpenCode-Integrationsdetails anzeigen"
        ))

        logButton = NSButton()
        logButton.isBordered = false
        logButton.title = ""
        logButton.setButtonType(.momentaryChange)
        logButton.focusRingType = .none
        logButton.target = self
        logButton.action = #selector(logPressed)
        logButton.imagePosition = .imageRight
        logButton.imageHugsTitle = true
        logButton.toolTip = L10n.t("Show engine log", "Engine-Log anzeigen")
        logButton.setAccessibilityLabel(L10n.t("Show engine log", "Engine-Log anzeigen"))

        settingsButton = makeIconButton(
            symbol: "gearshape",
            pointSize: 13,
            weight: .medium,
            action: #selector(settingsPressed)
        )
        settingsButton.toolTip = L10n.t("Settings", "Einstellungen")
        settingsButton.setAccessibilityLabel(L10n.t("Settings", "Einstellungen"))

        quitButton = makeIconButton(
            symbol: "power",
            pointSize: 13,
            weight: .medium,
            action: #selector(quitPressed)
        )
        quitButton.toolTip = L10n.t("Quit Local Model Launcher", "Local Model Launcher beenden")
        quitButton.setAccessibilityLabel(L10n.t("Quit Local Model Launcher", "Local Model Launcher beenden"))

        logContainer.isHidden = true
        logContainer.addSubview(logCardBackground)

        integrationContainer.isHidden = true
        integrationContainer.addSubview(integrationCardBackground)
        integrationContainer.addSubview(openCodePanel)

        logScrollView.hasVerticalScroller = true
        logScrollView.autohidesScrollers = true
        logScrollView.drawsBackground = false
        logScrollView.borderType = .noBorder
        logScrollView.scrollerStyle = .overlay

        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.isRichText = false
        logTextView.drawsBackground = false
        logTextView.textContainerInset = .zero
        logTextView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logTextView.textColor = Theme.primaryText.withAlphaComponent(0.72)
        logTextView.minSize = .zero
        logTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        logTextView.isVerticallyResizable = true
        logTextView.isHorizontallyResizable = false
        logTextView.autoresizingMask = [.width]
        logTextView.textContainer?.widthTracksTextView = true
        logTextView.textContainer?.containerSize = NSSize(
            width: 100,
            height: CGFloat.greatestFiniteMagnitude
        )
        logScrollView.documentView = logTextView
        logContainer.addSubview(logScrollView)

        let subviews: [NSView] = [
            logContainer,
            integrationContainer,
            statusDot,
            statusLabel,
            copyButton,
            integrationButton,
            logButton,
            settingsButton,
            quitButton,
            headerSeparator,
            panelSeparator,
            selectorButton,
            playButton,
        ]
        subviews.forEach(addSubview)
    }

    private func makeIconButton(
        symbol: String,
        pointSize: CGFloat,
        weight: NSFont.Weight,
        action: Selector
    ) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.title = ""
        button.setButtonType(.momentaryChange)
        button.focusRingType = .none
        button.image = Theme.symbolImage(symbol, pointSize: pointSize, weight: weight)
        button.imagePosition = .imageOnly
        button.contentTintColor = Theme.secondaryText
        button.target = self
        button.action = action
        return button
    }

    // MARK: - Render

    func render() {
        selectorButton.update(
            title: app.selectorTitle,
            selected: app.selectedModel,
            isScanning: app.isScanning,
            groups: app.modelGroups,
            enabled: !app.phase.isBusy
        )

        playButton.update(phase: app.phase, canPressPlay: app.canPressPlay)
        playButton.toolTip = app.playButtonHelp
        playButton.setAccessibilityLabel(app.playButtonHelp)

        statusDot.layer?.backgroundColor = statusColor.cgColor
        statusLabel.stringValue = app.statusText
        statusLabel.textColor = statusTextColor
        statusLabel.toolTip = app.statusText

        copyButton.isHidden = !app.phase.isRunning
        if !app.phase.isRunning {
            copyResetWorkItem?.cancel()
            copyButton.image = Theme.symbolImage("doc.on.doc", pointSize: 11, weight: .medium)
            copyButton.contentTintColor = Theme.secondaryText
        }

        let integrationExpanded = app.isIntegrationExpanded
        let integrationColor = integrationExpanded ? Theme.primaryText : Theme.secondaryText
        integrationButton.attributedTitle = NSAttributedString(
            string: "OpenCode",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: integrationColor,
            ]
        )
        integrationButton.image = Theme.symbolImage(
            "chevron.left.forwardslash.chevron.right",
            pointSize: 9,
            weight: .semibold
        )
        integrationButton.contentTintColor = integrationColor

        let logExpanded = app.isLogExpanded
        let logColor = logExpanded ? Theme.primaryText : Theme.secondaryText
        logButton.attributedTitle = NSAttributedString(
            string: "Log",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: logColor,
            ]
        )
        logButton.image = Theme.symbolImage(logExpanded ? "chevron.up" : "chevron.down", pointSize: 9, weight: .semibold)
        logButton.contentTintColor = logColor

        openCodePanel.render()

        needsLayout = true
        layoutSubtreeIfNeeded()
        presentAlertIfNeeded()
    }

    private var statusColor: NSColor {
        switch app.phase {
        case .stopped: Theme.stopped
        case .starting, .stopping: Theme.loading
        case .running: Theme.running
        case .failed: Theme.error
        }
    }

    private var statusTextColor: NSColor {
        switch app.phase {
        case .failed: Theme.error.withAlphaComponent(0.95)
        default: Theme.secondaryText
        }
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        let width = bounds.width
        let panel = app.bottomPanel
        let panelVisible = panel != .none
        let panelHeight = panelVisible ? Theme.logHeight : 0
        let statusY = panelHeight + (panelVisible ? 1 : 0)
        let headerSeparatorY = statusY + Theme.statusHeight
        let headerY = headerSeparatorY + 1
        let statusMidY = statusY + Theme.statusHeight / 2

        logContainer.isHidden = panel != .log
        integrationContainer.isHidden = panel != .integration
        panelSeparator.isHidden = !panelVisible
        if panelVisible {
            let panelFrame = NSRect(x: 0, y: 0, width: width, height: Theme.logHeight)
            panelSeparator.frame = NSRect(x: 0, y: panelHeight, width: width, height: 1)
            switch panel {
            case .log:
                logContainer.frame = panelFrame
                logCardBackground.frame = logContainer.bounds.insetBy(dx: 10, dy: 8)
                logScrollView.frame = logContainer.bounds.insetBy(dx: 24, dy: 16)
                updateLogTextIfNeeded()
            case .integration:
                integrationContainer.frame = panelFrame
                integrationCardBackground.frame = integrationContainer.bounds.insetBy(dx: 10, dy: 8)
                openCodePanel.frame = integrationContainer.bounds.insetBy(dx: 18, dy: 12)
                openCodePanel.needsLayout = true
            case .none:
                break
            }
        }

        headerSeparator.frame = NSRect(x: 0, y: headerSeparatorY, width: width, height: 1)

        // Selector and play button share the same height and center line.
        let controlY = headerY + (Theme.headerHeight - Theme.controlHeight) / 2
        let playX = width - Theme.horizontalPadding - Theme.playButtonSize
        let selectorW = playX - Theme.headerSpacing - Theme.horizontalPadding

        selectorButton.frame = NSRect(
            x: Theme.horizontalPadding,
            y: controlY,
            width: selectorW,
            height: Theme.controlHeight
        )
        playButton.frame = NSRect(
            x: playX,
            y: controlY + (Theme.controlHeight - Theme.playButtonSize) / 2,
            width: Theme.playButtonSize,
            height: Theme.playButtonSize
        )

        statusDot.frame = NSRect(x: Theme.horizontalPadding, y: statusMidY - 3.5, width: 7, height: 7)

        let iconButtonSize: CGFloat = 28
        let iconY = statusMidY - iconButtonSize / 2
        quitButton.frame = NSRect(
            x: width - Theme.horizontalPadding - iconButtonSize,
            y: iconY,
            width: iconButtonSize,
            height: iconButtonSize
        )
        settingsButton.frame = NSRect(
            x: quitButton.frame.minX - 2 - iconButtonSize,
            y: iconY,
            width: iconButtonSize,
            height: iconButtonSize
        )
        let logWidth = max(50, ceil(logButton.intrinsicContentSize.width) + 14)
        logButton.frame = NSRect(
            x: settingsButton.frame.minX - 4 - logWidth,
            y: statusMidY - 12,
            width: logWidth,
            height: 24
        )
        let integrationWidth = max(88, ceil(integrationButton.intrinsicContentSize.width) + 14)
        integrationButton.frame = NSRect(
            x: logButton.frame.minX - 6 - integrationWidth,
            y: statusMidY - 12,
            width: integrationWidth,
            height: 24
        )

        let labelX = statusDot.frame.maxX + 8
        let copyVisible = !copyButton.isHidden
        let rightLimit = integrationButton.frame.minX - (copyVisible ? 28 : 8)
        let availableWidth = max(40, rightLimit - labelX)
        let idealWidth = ceil(
            statusLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 16)).width
                ?? statusLabel.intrinsicContentSize.width
        ) + 1
        let labelWidth = min(idealWidth, availableWidth)
        statusLabel.frame = NSRect(x: labelX, y: statusMidY - 8, width: labelWidth, height: 16)

        if copyVisible {
            copyButton.frame = NSRect(
                x: statusLabel.frame.maxX + 2,
                y: statusMidY - 12,
                width: 24,
                height: 24
            )
        }
    }

    private func updateLogTextIfNeeded() {
        let displayText = app.logs.isEmpty
            ? L10n.t("No log output yet.", "Noch keine Log-Ausgabe.")
            : app.logs
        guard logTextView.string != displayText else { return }

        logTextView.textColor = app.logs.isEmpty
            ? Theme.secondaryText
            : Theme.primaryText.withAlphaComponent(0.72)
        logTextView.string = displayText

        let width = max(80, logScrollView.contentSize.width)
        let height = max(10, logScrollView.contentSize.height)
        logTextView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        guard let container = logTextView.textContainer,
              let layoutManager = logTextView.layoutManager else { return }
        container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        container.widthTracksTextView = true
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        logTextView.frame = NSRect(x: 0, y: 0, width: width, height: max(height, ceil(used.height) + 6))

        DispatchQueue.main.async { [weak self] in
            guard let self, !self.logContainer.isHidden else { return }
            self.logTextView.scrollToEndOfDocument(nil)
        }
    }

    // MARK: - Actions

    @objc private func playPressed() {
        app.toggleEngine()
    }

    @objc private func copyPressed() {
        app.copyEndpoint()
        copyButton.image = Theme.symbolImage("checkmark", pointSize: 11, weight: .semibold)
        copyButton.contentTintColor = Theme.running
        copyResetWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.app.phase.isRunning else { return }
            self.copyButton.image = Theme.symbolImage("doc.on.doc", pointSize: 11, weight: .medium)
            self.copyButton.contentTintColor = Theme.secondaryText
        }
        copyResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    #if DEBUG
    func writeOpenCodeForSnapshot() {
        openCodePanel.writeConfiguration()
    }
    #endif

    @objc private func integrationPressed() {
        app.isIntegrationExpanded.toggle()
    }

    @objc private func logPressed() {
        app.isLogExpanded.toggle()
    }

    @objc private func settingsPressed() {
        onOpenSettings?()
    }

    @objc private func quitPressed() {
        onQuit?()
    }

    // MARK: - Alerts

    private func presentAlertIfNeeded() {
        guard let alert = app.alert, presentingAlertID != alert.id else { return }
        presentingAlertID = alert.id

        let nsAlert = NSAlert()
        switch alert {
        case .noModels(let folderName):
            nsAlert.alertStyle = .informational
            nsAlert.messageText = L10n.t("No models found", "Keine Modelle gefunden")
            nsAlert.informativeText = L10n.t(
                "“\(folderName)” does not contain any GGUF or MLX models.",
                "„\(folderName)“ enthält keine GGUF- oder MLX-Modelle."
            )
            nsAlert.addButton(withTitle: "OK")
        case .largeModel(let model):
            nsAlert.alertStyle = .warning
            nsAlert.messageText = L10n.t("Large model", "Großes Modell")
            let modelSize = Theme.formatBytes(model.sizeBytes)
            let memory = Theme.formatBytes(Int64(ProcessInfo.processInfo.physicalMemory))
            nsAlert.informativeText = L10n.t(
                "\(model.displayName) needs at least \(modelSize) on disk and this Mac has \(memory) of unified memory. Loading it may slow down or freeze the system.",
                "\(model.displayName) belegt mindestens \(modelSize) und dieser Mac hat \(memory) gemeinsamen Arbeitsspeicher. Das Laden kann das System stark verlangsamen oder einfrieren."
            )
            nsAlert.addButton(withTitle: L10n.t("Start Anyway", "Trotzdem starten"))
            nsAlert.addButton(withTitle: L10n.t("Cancel", "Abbrechen")).keyEquivalent = "\u{1b}"
        }

        NSApp.activate()
        let response = nsAlert.runModal()
        presentingAlertID = nil
        app.alert = nil
        if case .largeModel(let model) = alert, response == .alertFirstButtonReturn {
            app.startAfterConfirmation(model)
        }
    }
}

// MARK: - Play button

@MainActor
final class PlayButton: NSButton {
    private let backgroundView: NSView
    private let iconView = NSImageView()
    private let spinner = NSProgressIndicator()
    private var iconOffsetX: CGFloat = 0

    override init(frame frameRect: NSRect) {
        self.backgroundView = Theme.makeGlassBackground(
            cornerRadius: 24,
            tint: NSColor.white.withAlphaComponent(0.14),
            interactive: true,
            fallbackColor: NSColor.white.withAlphaComponent(0.12)
        )
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 24
        layer?.masksToBounds = true
        addSubview(backgroundView)

        iconView.imageAlignment = .alignCenter
        iconView.imageScaling = .scaleNone
        iconView.isHidden = true
        addSubview(iconView)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        backgroundView.frame = bounds
        iconView.frame = bounds.offsetBy(dx: iconOffsetX, dy: 0)
        let size: CGFloat = 16
        spinner.frame = NSRect(
            x: bounds.midX - size / 2,
            y: bounds.midY - size / 2,
            width: size,
            height: size
        )
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        layer?.opacity = flag ? 0.8 : 1
    }

    func update(phase: EnginePhase, canPressPlay: Bool) {
        let glass = Theme.usesLiquidGlass

        let fallbackColor: NSColor
        let glassTint: NSColor
        switch phase {
        case .running:
            fallbackColor = .white
            glassTint = NSColor.systemRed.withAlphaComponent(0.50)
        case .stopped, .failed:
            fallbackColor = canPressPlay ? .white : NSColor.white.withAlphaComponent(0.12)
            glassTint = canPressPlay
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.white.withAlphaComponent(0.05)
        case .starting, .stopping:
            fallbackColor = NSColor.white.withAlphaComponent(0.12)
            glassTint = NSColor.white.withAlphaComponent(0.10)
        }
        Theme.updateGlassTint(backgroundView, tint: glassTint, fallbackColor: fallbackColor)

        spinner.stopAnimation(nil)
        spinner.isHidden = true
        iconView.isHidden = true
        iconOffsetX = 0

        switch phase {
        case .starting, .stopping:
            spinner.isHidden = false
            spinner.startAnimation(nil)
        case .running:
            iconView.isHidden = false
            iconView.image = Theme.symbolImage("stop.fill", pointSize: 15, weight: .bold)
            iconView.contentTintColor = glass ? .white : .black
        case .stopped, .failed:
            iconView.isHidden = false
            iconView.image = Theme.symbolImage("play.fill", pointSize: 17, weight: .bold)
            if glass {
                iconView.contentTintColor = canPressPlay ? .white : NSColor.white.withAlphaComponent(0.35)
            } else {
                iconView.contentTintColor = canPressPlay ? .black : NSColor.white.withAlphaComponent(0.25)
            }
            iconOffsetX = 1.5
        }

        isEnabled = canPressPlay
        needsLayout = true
    }
}

// MARK: - Model selector

/// Small format badge (GGUF / MLX) whose label is centered both horizontally
/// and vertically using CoreText typographic metrics.
@MainActor
final class FormatBadgeView: NSView {
    var text: String = "" {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
            setAccessibilityLabel(text)
        }
    }

    private let badgeFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    private let badgeColor = Theme.primaryText.withAlphaComponent(0.72)
    private let horizontalPadding: CGFloat = 8
    private let badgeHeight: CGFloat = 18

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func attributedText() -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: badgeFont,
            .foregroundColor: badgeColor,
        ])
    }

    private func textWidth() -> CGFloat {
        let line = CTLineCreateWithAttributedString(attributedText())
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(textWidth()) + horizontalPadding * 2, height: badgeHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(
            roundedRect: bounds,
            xRadius: badgeHeight / 2,
            yRadius: badgeHeight / 2
        )
        NSColor.white.withAlphaComponent(0.10).setFill()
        background.fill()

        let line = CTLineCreateWithAttributedString(attributedText())
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        // Center the line box vertically, then draw with CoreText's baseline origin.
        let baselineY = (bounds.height - (ascent + descent)) / 2 + descent
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: (bounds.width - width) / 2, y: baselineY)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

@MainActor
final class ModelSelectorButton: NSButton {
    var onSelectModel: ((String) -> Void)?
    var onAddFolder: (() -> Void)?
    var onRescan: (() -> Void)?

    private let backgroundView: NSView
    private let badgeView = FormatBadgeView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private let spinner = NSProgressIndicator()

    private var groups: [ModelGroup] = []
    private var selectedModelID: String?

    init() {
        self.backgroundView = Theme.makeGlassBackground(
            cornerRadius: 24,
            tint: NSColor.black.withAlphaComponent(0.16),
            interactive: true,
            fallbackColor: Theme.surface,
            borderColor: Theme.stroke
        )
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        target = self
        action = #selector(showMenu)
        addSubview(backgroundView)

        badgeView.isHidden = true
        addSubview(badgeView)

        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = Theme.primaryText
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        addSubview(titleLabel)

        chevron.image = Theme.symbolImage("chevron.up.chevron.down", pointSize: 10, weight: .semibold)
        chevron.contentTintColor = Theme.secondaryText
        chevron.imageAlignment = .alignCenter
        chevron.imageScaling = .scaleNone
        addSubview(chevron)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        title: String,
        selected: LocalModel?,
        isScanning: Bool,
        groups: [ModelGroup],
        enabled: Bool
    ) {
        self.groups = groups
        self.selectedModelID = selected?.id

        titleLabel.stringValue = title
        titleLabel.textColor = selected == nil && !isScanning ? Theme.secondaryText : Theme.primaryText

        spinner.stopAnimation(nil)
        spinner.isHidden = !isScanning
        if isScanning {
            spinner.startAnimation(nil)
        }

        if let selected, !isScanning {
            badgeView.text = selected.format.rawValue
            badgeView.isHidden = false
        } else {
            badgeView.isHidden = true
        }

        isEnabled = enabled
        alphaValue = enabled ? 1 : 0.55
        toolTip = title
        setAccessibilityLabel(L10n.t("Model", "Modell"))
        setAccessibilityValue(title)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        backgroundView.frame = bounds
        let midY = bounds.height / 2
        var x: CGFloat = 16

        if !spinner.isHidden {
            spinner.frame = NSRect(x: x, y: midY - 8, width: 16, height: 16)
            x += 16 + 8
        } else if !badgeView.isHidden {
            let badgeSize = badgeView.intrinsicContentSize
            badgeView.frame = NSRect(
                x: x,
                y: midY - badgeSize.height / 2,
                width: badgeSize.width,
                height: badgeSize.height
            )
            badgeView.needsDisplay = true
            x = badgeView.frame.maxX + 10
        }

        let chevronWidth: CGFloat = 12
        let chevronX = bounds.width - 16 - chevronWidth
        chevron.frame = NSRect(x: chevronX, y: midY - 6, width: chevronWidth, height: 12)
        titleLabel.frame = NSRect(x: x, y: midY - 9, width: max(10, chevronX - 10 - x), height: 18)
    }

    @objc private func showMenu() {
        guard isEnabled else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        if groups.isEmpty {
            menu.addItem(menuItem(
                title: L10n.t("Add Model Folder…", "Modellordner hinzufügen…"),
                action: #selector(addFolderItem)
            ))
        } else {
            for group in groups {
                let header = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)

                for model in group.models {
                    let item = menuItem(
                        title: "\(model.displayName) — \(model.format.rawValue), \(Theme.formatBytes(model.sizeBytes))",
                        action: #selector(selectModelItem(_:))
                    )
                    item.representedObject = model.id
                    item.state = model.id == selectedModelID ? .on : .off
                    menu.addItem(item)
                }
            }
            menu.addItem(.separator())
            menu.addItem(menuItem(
                title: L10n.t("Add Model Folder…", "Modellordner hinzufügen…"),
                action: #selector(addFolderItem)
            ))
            menu.addItem(menuItem(
                title: L10n.t("Rescan Library", "Bibliothek neu einlesen"),
                action: #selector(rescanItem)
            ))
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
    }

    private func menuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        return item
    }

    @objc private func selectModelItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onSelectModel?(id)
    }

    @objc private func addFolderItem() {
        onAddFolder?()
    }

    @objc private func rescanItem() {
        onRescan?()
    }
}
