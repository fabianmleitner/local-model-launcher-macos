import AppKit
import LocalStarterCore

@MainActor
final class SettingsWindowController: NSWindowController {
    private let app: AppModel
    private let content: SettingsContentView

    init(app: AppModel) {
        self.app = app
        self.content = SettingsContentView(app: app)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.t("Settings", "Einstellungen")
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = SettingsContentView.backgroundColor
        window.contentView = content
        window.center()

        super.init(window: window)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .appModelDidChange,
            object: app
        )
        content.render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        content.render()
        window?.makeKeyAndOrderFront(sender)
    }

    @objc private func modelDidChange() {
        content.render()
    }
}

@MainActor
final class SettingsContentView: NSView, NSTextFieldDelegate {
    static let backgroundColor = NSColor(calibratedWhite: 0.075, alpha: 1)

    private let app: AppModel
    private let contentWidth: CGFloat = 472

    private let portField = NSTextField()
    private let contextPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let endpointLabel = Theme.label(
        "",
        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
        color: Theme.primaryText,
        selectable: true
    )
    private let modelLabel = Theme.label(
        OpenCodeConfig.modelReference,
        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
        color: Theme.primaryText,
        selectable: true
    )
    private var copyEndpointButton: NSButton!
    private var copyModelButton: NSButton!
    private let copyConfigButton = NSButton()
    private let folderPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private var removeFolderButton: NSButton!
    private let addFolderButton = NSButton()

    private var folderPaths: [String] = []
    private var contextChoices: [Int] = []
    private var copiedConfig = false
    private var copiedEndpoint = false
    private var copiedModel = false
    private var copyResetWorkItem: DispatchWorkItem?

    init(app: AppModel) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 470))
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = Self.backgroundColor.cgColor

        // Port
        portField.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        portField.alignment = .right
        portField.isBezeled = true
        portField.bezelStyle = .roundedBezel
        portField.delegate = self
        portField.translatesAutoresizingMaskIntoConstraints = false
        portField.widthAnchor.constraint(equalToConstant: 84).isActive = true
        portField.setAccessibilityLabel(L10n.t("Port", "Port"))

        // Context
        contextPopUp.target = self
        contextPopUp.action = #selector(contextChanged)
        contextPopUp.setAccessibilityLabel(L10n.t("Context Size", "Kontextgröße"))

        // Endpoint + copy
        endpointLabel.cell?.lineBreakMode = .byTruncatingMiddle
        endpointLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        endpointLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyEndpointButton = makeIconButton(
            symbol: "doc.on.doc",
            pointSize: 11,
            weight: .medium,
            action: #selector(copyEndpointPressed)
        )
        copyEndpointButton.toolTip = L10n.t("Copy API address", "API-Adresse kopieren")
        copyEndpointButton.setContentHuggingPriority(.required, for: .horizontal)

        let endpointRow = makeRow(
            [rowLabel(L10n.t("Base URL", "Base-URL")), endpointLabel, copyEndpointButton],
            width: contentWidth
        )

        modelLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        modelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        copyModelButton = makeIconButton(
            symbol: "doc.on.doc",
            pointSize: 11,
            weight: .medium,
            action: #selector(copyModelPressed)
        )
        copyModelButton.toolTip = L10n.t("Copy model ID", "Modell-ID kopieren")
        copyModelButton.setContentHuggingPriority(.required, for: .horizontal)
        let modelRow = makeRow(
            [rowLabel(L10n.t("Model ID", "Modell-ID")), modelLabel, copyModelButton],
            width: contentWidth
        )

        // Copy OpenCode config
        copyConfigButton.title = L10n.t("Copy OpenCode Configuration", "OpenCode-Konfiguration kopieren")
        copyConfigButton.bezelStyle = .rounded
        copyConfigButton.target = self
        copyConfigButton.action = #selector(copyConfigPressed)

        // Folders
        folderPopUp.target = self
        folderPopUp.action = #selector(folderSelectionChanged)
        folderPopUp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        folderPopUp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderPopUp.setAccessibilityLabel(L10n.t("Model Folders", "Modellordner"))

        removeFolderButton = makeIconButton(
            symbol: "minus.circle",
            pointSize: 13,
            weight: .regular,
            action: #selector(removeFolderPressed)
        )
        removeFolderButton.toolTip = L10n.t("Remove folder", "Ordner entfernen")
        removeFolderButton.setContentHuggingPriority(.required, for: .horizontal)

        let folderRow = makeRow([folderPopUp, removeFolderButton], width: contentWidth)

        addFolderButton.title = L10n.t("Add Model Folder…", "Modellordner hinzufügen…")
        addFolderButton.bezelStyle = .rounded
        addFolderButton.target = self
        addFolderButton.action = #selector(addFolderPressed)

        // Stack
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            stack.widthAnchor.constraint(equalToConstant: contentWidth),
        ])

        func addSection(_ title: String) {
            stack.addArrangedSubview(sectionTitle(title))
        }

        func addRow(_ views: [NSView]) {
            let row = NSStackView(views: views)
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            stack.addArrangedSubview(row)
        }

        addSection("Server")
        addRow([rowLabel("Port"), portField])
        addRow([rowLabel(L10n.t("Context Size", "Kontextgröße")), contextPopUp])
        let serverCaption = caption(L10n.t(
            "Changes apply the next time the engine starts. The port must stay free; OpenCode uses the same address.",
            "Änderungen gelten beim nächsten Start der Engine. Der Port muss frei bleiben; OpenCode nutzt dieselbe Adresse."
        ))
        stack.addArrangedSubview(serverCaption)
        stack.setCustomSpacing(16, after: serverCaption)

        addSeparator(to: stack)

        addSection("OpenCode")
        stack.addArrangedSubview(endpointRow)
        stack.addArrangedSubview(modelRow)
        stack.addArrangedSubview(copyConfigButton)
        let openCodeCaption = caption(L10n.t(
            "Select \(OpenCodeConfig.modelReference) in OpenCode. The API model is \(EngineCommand.modelID) and the API key placeholder is \(OpenCodeConfig.apiKeyPlaceholder). Paste the copied “providers” entry into your opencode.jsonc.",
            "Wähle in OpenCode \(OpenCodeConfig.modelReference). Das API-Modell ist \(EngineCommand.modelID), der API-Key-Platzhalter ist \(OpenCodeConfig.apiKeyPlaceholder). Füge den kopierten „providers“-Eintrag in deine opencode.jsonc ein."
        ))
        stack.addArrangedSubview(openCodeCaption)
        stack.setCustomSpacing(16, after: openCodeCaption)

        addSeparator(to: stack)

        addSection(L10n.t("Model Folders", "Modellordner"))
        stack.addArrangedSubview(folderRow)
        stack.addArrangedSubview(addFolderButton)

        stack.setCustomSpacing(14, after: stack.arrangedSubviews[0])
    }

    private func sectionTitle(_ title: String) -> NSTextField {
        Theme.label(
            title.uppercased(),
            font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            color: Theme.secondaryText
        )
    }

    private func rowLabel(_ title: String) -> NSTextField {
        let label = Theme.label(title, font: Theme.primaryFont, color: Theme.primaryText)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 116).isActive = true
        return label
    }

    private func caption(_ text: String) -> NSTextField {
        let label = Theme.label(text, font: Theme.captionFont, color: Theme.secondaryText, lines: 0)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        return label
    }

    private func makeRow(_ views: [NSView], width: CGFloat) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }

    private func addSeparator(to stack: NSStackView) {
        let separator = Theme.separatorView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        separator.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        stack.addArrangedSubview(separator)
        stack.setCustomSpacing(16, after: separator)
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
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    // MARK: - Render

    func render() {
        let busy = app.phase.isBusy

        portField.isEnabled = !busy
        if portField.currentEditor() == nil {
            portField.stringValue = String(app.settings.port)
        }

        contextPopUp.isEnabled = !busy
        if contextChoices != app.contextChoices {
            contextChoices = app.contextChoices
            contextPopUp.removeAllItems()
            for choice in contextChoices {
                contextPopUp.addItem(withTitle: contextLabel(choice))
                contextPopUp.lastItem?.tag = choice
            }
        }
        if let index = contextChoices.firstIndex(of: app.settings.contextSize) {
            contextPopUp.selectItem(at: index)
        }

        endpointLabel.stringValue = app.endpointText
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

        folderPaths = app.settings.libraryFolders
        let previousIndex = folderPopUp.indexOfSelectedItem
        folderPopUp.removeAllItems()
        if folderPaths.isEmpty {
            folderPopUp.addItem(withTitle: L10n.t("No folders added yet", "Noch keine Ordner hinzugefügt"))
            folderPopUp.isEnabled = false
            removeFolderButton.isEnabled = false
        } else {
            for path in folderPaths {
                let name = URL(fileURLWithPath: path).lastPathComponent
                folderPopUp.addItem(withTitle: name.isEmpty ? path : "\(name) — \(path)")
            }
            let clamped = min(max(previousIndex, 0), folderPaths.count - 1)
            folderPopUp.selectItem(at: clamped)
            folderPopUp.isEnabled = true
            removeFolderButton.isEnabled = !busy
        }

        addFolderButton.isEnabled = !busy && !app.isScanning
    }

    private func contextLabel(_ size: Int) -> String {
        if size % 1024 == 0 {
            let thousands = size / 1024
            return L10n.t("\(thousands)K tokens", "\(thousands)K Tokens")
        }
        return L10n.t("\(size) tokens", "\(size) Tokens")
    }

    // MARK: - Actions

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === portField else { return }
        let text = portField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let port = Int(text), (1024...65535).contains(port) {
            app.setPort(port)
        }
        portField.stringValue = String(app.settings.port)
    }

    @objc private func contextChanged() {
        guard let choice = contextPopUp.selectedItem?.tag else { return }
        app.setContextSize(choice)
    }

    @objc private func copyEndpointPressed() {
        app.copyEndpoint()
        copiedEndpoint = true
        scheduleCopyFeedbackReset()
        render()
    }

    @objc private func copyModelPressed() {
        app.copyModelReference()
        copiedModel = true
        scheduleCopyFeedbackReset()
        render()
    }

    @objc private func copyConfigPressed() {
        app.copyOpenCodeConfig()
        copiedConfig = true
        scheduleCopyFeedbackReset()
        render()
    }

    private func scheduleCopyFeedbackReset() {
        copyResetWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.copiedConfig = false
            self.copiedEndpoint = false
            self.copiedModel = false
            self.render()
        }
        copyResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    @objc private func addFolderPressed() {
        app.presentAddFolderPanel()
    }

    @objc private func removeFolderPressed() {
        let index = folderPopUp.indexOfSelectedItem
        guard folderPaths.indices.contains(index) else { return }
        app.removeFolder(folderPaths[index])
    }

    @objc private func folderSelectionChanged() {
        // Only used to choose which folder the minus button removes.
    }
}
