import AppKit
import LocalStarterCore

/// Integration details shown inline below the status row (same slot as Log).
@MainActor
final class OpenCodePanelView: NSView {
    private let app: AppModel

    private let endpointTitle = Theme.label("Base URL", font: NSFont.systemFont(ofSize: 11, weight: .medium), color: Theme.secondaryText)
    private let modelTitle = Theme.label("Model ID", font: NSFont.systemFont(ofSize: 11, weight: .medium), color: Theme.secondaryText)
    private let endpointValue = Theme.label(
        "",
        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
        color: Theme.primaryText,
        selectable: true
    )
    private let modelValue = Theme.label(
        OpenCodeConfig.modelReference,
        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
        color: Theme.primaryText,
        selectable: true
    )
    private let modelNameTitle = Theme.label(
        L10n.t("Model Name", "Modellname"),
        font: NSFont.systemFont(ofSize: 11, weight: .medium),
        color: Theme.secondaryText
    )
    private let modelNameValue = Theme.label(
        "",
        font: NSFont.systemFont(ofSize: 13, weight: .medium),
        color: Theme.primaryText,
        selectable: true
    )
    private let hintLabel = Theme.label(
        "",
        font: Theme.captionFont,
        color: Theme.secondaryText
    )
    private let copyConfigButton = NSButton()
    private let writeConfigButton = NSButton()

    private var copyEndpointButton: NSButton!
    private var copyModelButton: NSButton!

    private var copiedEndpoint = false
    private var copiedModel = false
    private var copiedConfig = false
    private var wasRunning = false
    private var resetWorkItem: DispatchWorkItem?
    private var feedbackResetWorkItem: DispatchWorkItem?

    private static var defaultHintText: String {
        L10n.t(
            "“Write” adds this model while it runs; stopping it removes the entry again.",
            "„Eintragen“ fügt dieses Modell hinzu, solange es läuft; beim Stoppen wird es wieder entfernt."
        )
    }

    private static var defaultHintTooltip: String {
        L10n.t(
            "Available while the engine is running. Writes the selected model name into the Local Model Launcher entry in ~/.config/opencode/opencode.jsonc (or opencode.json). Stopping the model, an engine failure, quitting Local Model Launcher or a stale entry on the next launch removes it again and restores the previous default model and any $schema that Local Model Launcher added. The reference localstarter/local stays stable while the model runs.",
            "Verfügbar, solange die Engine läuft. Schreibt den Namen des ausgewählten Modells in den Local Model Launcher-Eintrag in ~/.config/opencode/opencode.jsonc (oder opencode.json). Beim Stoppen des Modells, bei einem Engine-Fehler, beim Beenden von Local Model Launcher oder als veralteter Eintrag beim nächsten Start wird er wieder entfernt; ein zuvor gesetztes Standardmodell und ein von Local Model Launcher ergänztes $schema werden wiederhergestellt. Die Referenz localstarter/local bleibt während des Betriebs stabil."
        )
    }

    private static var writeEnabledTooltip: String {
        L10n.t(
            "Adds the selected model as Local Model Launcher provider while it is running. Stopping the model removes the entry again.",
            "Fügt das ausgewählte Modell als Local Model Launcher-Provider hinzu, solange es läuft. Beim Stoppen des Modells wird der Eintrag wieder entfernt."
        )
    }

    private static var writeDisabledTooltip: String {
        L10n.t(
            "Start the model first — the OpenCode entry is only active while it runs.",
            "Starte zuerst das Modell – der OpenCode-Eintrag ist nur aktiv, solange es läuft."
        )
    }

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        endpointValue.cell?.lineBreakMode = .byTruncatingMiddle
        endpointValue.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        modelValue.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        modelValue.toolTip = L10n.t(
            "OpenCode reference: \(OpenCodeConfig.modelReference). API model: \(EngineCommand.modelID), API key placeholder: \(OpenCodeConfig.apiKeyPlaceholder).",
            "OpenCode-Referenz: \(OpenCodeConfig.modelReference). API-Modell: \(EngineCommand.modelID), API-Key-Platzhalter: \(OpenCodeConfig.apiKeyPlaceholder)."
        )
        modelNameValue.cell?.lineBreakMode = .byTruncatingTail
        modelNameValue.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyEndpointButton = makeIconButton(
            symbol: "doc.on.doc",
            pointSize: 11,
            weight: .medium,
            action: #selector(copyEndpointPressed)
        )
        copyEndpointButton.toolTip = L10n.t("Copy base URL", "Base-URL kopieren")
        copyEndpointButton.setAccessibilityLabel(L10n.t("Copy base URL", "Base-URL kopieren"))

        copyModelButton = makeIconButton(
            symbol: "doc.on.doc",
            pointSize: 11,
            weight: .medium,
            action: #selector(copyModelPressed)
        )
        copyModelButton.toolTip = L10n.t("Copy model ID", "Modell-ID kopieren")
        copyModelButton.setAccessibilityLabel(L10n.t("Copy model ID", "Modell-ID kopieren"))

        copyConfigButton.title = L10n.t("Copy OpenCode Configuration", "OpenCode-Konfiguration kopieren")
        copyConfigButton.bezelStyle = .rounded
        copyConfigButton.target = self
        copyConfigButton.action = #selector(copyConfigPressed)

        writeConfigButton.title = L10n.t("Write to OpenCode Config", "In OpenCode eintragen")
        writeConfigButton.bezelStyle = .rounded
        writeConfigButton.bezelColor = .controlAccentColor
        writeConfigButton.target = self
        writeConfigButton.action = #selector(writeConfigPressed)
        writeConfigButton.toolTip = Self.writeDisabledTooltip

        hintLabel.stringValue = Self.defaultHintText
        hintLabel.toolTip = Self.defaultHintTooltip
        hintLabel.maximumNumberOfLines = 2
        hintLabel.lineBreakMode = .byWordWrapping
        hintLabel.usesSingleLineMode = false
        hintLabel.cell?.wraps = true
        hintLabel.cell?.isScrollable = false

        let subviews: [NSView] = [
            endpointTitle,
            endpointValue,
            copyEndpointButton,
            modelTitle,
            modelValue,
            copyModelButton,
            modelNameTitle,
            modelNameValue,
            copyConfigButton,
            writeConfigButton,
            hintLabel,
        ]
        subviews.forEach(addSubview)
        refreshCopyFeedback()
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

    func render() {
        endpointValue.stringValue = app.endpointText
        modelNameValue.stringValue = app.openCodeModelName
        modelNameValue.toolTip = app.openCodeModelName

        let isRunning = app.phase.isRunning
        if wasRunning && !isRunning {
            // The engine stopped and the config entry was removed/restored.
            resetHint()
        }
        wasRunning = isRunning
        writeConfigButton.isEnabled = isRunning
        writeConfigButton.toolTip = isRunning ? Self.writeEnabledTooltip : Self.writeDisabledTooltip

        refreshCopyFeedback()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let copyX = width - 24
        let valueX: CGFloat = 100
        let valueWidth = max(80, copyX - 8 - valueX)

        // Center the whole content block vertically so top and bottom padding
        // stay balanced at any panel height.
        let rowHeight: CGFloat = 24
        let rowGap: CGFloat = 6
        let rowToButtonsGap: CGFloat = 10
        let buttonHeight: CGFloat = 26
        let buttonsToHintGap: CGFloat = 6
        let hintHeight: CGFloat = 28
        let blockHeight = rowHeight * 3 + rowGap * 2 + rowToButtonsGap + buttonHeight + buttonsToHintGap + hintHeight
        let topMargin = max(0, (height - blockHeight) / 2)

        let endpointTop = height - topMargin
        let endpointRowY = endpointTop - rowHeight
        endpointTitle.frame = NSRect(x: 0, y: endpointRowY + 4, width: 92, height: 16)
        endpointValue.frame = NSRect(x: valueX, y: endpointRowY + 4, width: valueWidth, height: 16)
        copyEndpointButton.frame = NSRect(x: copyX, y: endpointRowY, width: 24, height: 24)

        let modelTop = endpointRowY - rowGap
        let modelRowY = modelTop - rowHeight
        modelTitle.frame = NSRect(x: 0, y: modelRowY + 4, width: 92, height: 16)
        modelValue.frame = NSRect(x: valueX, y: modelRowY + 4, width: valueWidth, height: 16)
        copyModelButton.frame = NSRect(x: copyX, y: modelRowY, width: 24, height: 24)

        let nameTop = modelRowY - rowGap
        let nameRowY = nameTop - rowHeight
        modelNameTitle.frame = NSRect(x: 0, y: nameRowY + 4, width: 92, height: 16)
        modelNameValue.frame = NSRect(x: valueX, y: nameRowY + 4, width: max(80, width - valueX), height: 16)

        let buttonY = nameRowY - rowToButtonsGap - buttonHeight
        let copyWidth = max(200, ceil(copyConfigButton.intrinsicContentSize.width) + 24)
        copyConfigButton.frame = NSRect(x: 0, y: buttonY, width: copyWidth, height: buttonHeight)
        let writeWidth = max(160, ceil(writeConfigButton.intrinsicContentSize.width) + 24)
        writeConfigButton.frame = NSRect(
            x: copyConfigButton.frame.maxX + 10,
            y: buttonY,
            width: writeWidth,
            height: buttonHeight
        )

        hintLabel.frame = NSRect(
            x: 0,
            y: buttonY - buttonsToHintGap - hintHeight,
            width: width,
            height: hintHeight
        )
    }

    // MARK: - Actions

    @objc private func copyEndpointPressed() {
        app.copyEndpoint()
        copiedEndpoint = true
        scheduleReset()
        refreshCopyFeedback()
    }

    @objc private func copyModelPressed() {
        app.copyModelReference()
        copiedModel = true
        scheduleReset()
        refreshCopyFeedback()
    }

    @objc private func copyConfigPressed() {
        app.copyOpenCodeConfig()
        copiedConfig = true
        scheduleReset()
        refreshCopyFeedback()
    }

    @objc private func writeConfigPressed() {
        writeConfiguration()
    }

    func writeConfiguration() {
        guard app.phase.isRunning else {
            showFeedback(Self.writeDisabledTooltip, color: Theme.secondaryText, resetAfter: 5)
            return
        }

        do {
            let modelName = app.openCodeModelName
            guard let result = try app.installOpenCodeIntegration() else {
                showFeedback(Self.writeDisabledTooltip, color: Theme.secondaryText, resetAfter: 5)
                return
            }
            let path = abbreviatedPath(result.fileURL)
            let message: String
            if let backupURL = result.backupURL {
                message = L10n.t(
                    "Added \(modelName) to \(path) (backup: \(backupURL.lastPathComponent)). Restart OpenCode.",
                    "\(modelName) in \(path) eingetragen (Backup: \(backupURL.lastPathComponent)). Starte OpenCode neu."
                )
            } else if result.setAsDefaultModel {
                message = L10n.t(
                    "Added \(modelName) to \(path) as default model. Restart OpenCode.",
                    "\(modelName) in \(path) als Standardmodell eingetragen. Starte OpenCode neu."
                )
            } else {
                message = L10n.t(
                    "Added \(modelName) to \(path). Existing default model kept. Restart OpenCode.",
                    "\(modelName) in \(path) eingetragen. Vorhandenes Standardmodell bleibt erhalten. Starte OpenCode neu."
                )
            }
            showFeedback(message, color: Theme.running, resetAfter: 8)
        } catch {
            let message = L10n.t(
                "Could not update OpenCode config: \(error.localizedDescription)",
                "OpenCode-Konfiguration konnte nicht aktualisiert werden: \(error.localizedDescription)"
            )
            showFeedback(message, color: Theme.error, resetAfter: 10)
        }
    }

    private func showFeedback(_ message: String, color: NSColor, resetAfter seconds: TimeInterval) {
        hintLabel.stringValue = message
        hintLabel.textColor = color
        hintLabel.toolTip = message
        feedbackResetWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.resetHint()
        }
        feedbackResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
    }

    private func resetHint() {
        hintLabel.stringValue = Self.defaultHintText
        hintLabel.textColor = Theme.secondaryText
        hintLabel.toolTip = Self.defaultHintTooltip
    }

    private func abbreviatedPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func scheduleReset() {
        resetWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.copiedEndpoint = false
            self.copiedModel = false
            self.copiedConfig = false
            self.refreshCopyFeedback()
        }
        resetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    private func refreshCopyFeedback() {
        copyEndpointButton.image = Theme.symbolImage(
            copiedEndpoint ? "checkmark" : "doc.on.doc",
            pointSize: 11,
            weight: copiedEndpoint ? .semibold : .medium
        )
        copyEndpointButton.contentTintColor = copiedEndpoint ? Theme.running : Theme.secondaryText

        copyModelButton.image = Theme.symbolImage(
            copiedModel ? "checkmark" : "doc.on.doc",
            pointSize: 11,
            weight: copiedModel ? .semibold : .medium
        )
        copyModelButton.contentTintColor = copiedModel ? Theme.running : Theme.secondaryText

        copyConfigButton.title = copiedConfig
            ? L10n.t("Copied", "Kopiert")
            : L10n.t("Copy OpenCode Configuration", "OpenCode-Konfiguration kopieren")
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
}
