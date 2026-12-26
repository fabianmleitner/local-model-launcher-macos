import AppKit

@MainActor
final class TrayPopoverContentViewController: NSViewController {
    private let contentView: NSView

    init(contentView: NSView) {
        self.contentView = contentView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = contentView
    }
}

/// Menu bar (tray) controller: owns the status item and the Liquid Glass popover.
@MainActor
final class TrayController: NSObject, NSPopoverDelegate {
    private let app: AppModel
    private let mainView: MainContentView
    private let contentController: TrayPopoverContentViewController
    private let statusItem: NSStatusItem
    private let popover = NSPopover()

    var onOpenSettings: (() -> Void)?

    init(app: AppModel) {
        self.app = app
        self.mainView = MainContentView(app: app)
        self.contentController = TrayPopoverContentViewController(contentView: mainView)
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        mainView.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        mainView.onQuit = {
            NSApp.terminate(nil)
        }

        popover.contentViewController = contentController
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self

        configureStatusItem()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .appModelDidChange,
            object: app
        )

        mainView.render()
        updateStatusItem()
        updateContentSize(animated: false)

        #if DEBUG
        if ProcessInfo.processInfo.environment["LOCALSTARTER_DEBUG_SHOW_POPOVER"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.showPopover()
            }
        }
        #endif
    }

    // MARK: - Status item

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // 20% smaller than the original 17 pt tray icon.
        button.image = BrandGlyph.trayImage(pointSize: 13.6)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.setAccessibilityLabel("Local Model Launcher")
    }

    @objc private func modelDidChange() {
        mainView.render()
        updateContentSize(animated: popover.isShown)
        updateStatusItem()
    }

    private func updateStatusItem() {
        let status: String
        switch app.phase {
        case .stopped:
            status = L10n.t("Stopped", "Gestoppt")
        case .starting(let model):
            status = L10n.t("Loading \(model.displayName)", "Lädt \(model.displayName)")
        case .running(let model):
            status = L10n.t("Running \(model.displayName)", "Läuft \(model.displayName)")
        case .stopping:
            status = L10n.t("Stopping…", "Wird gestoppt…")
        case .failed(let message):
            status = L10n.t("Error: \(message)", "Fehler: \(message)")
        }
        statusItem.button?.toolTip = "Local Model Launcher — \(status)"
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
        } else {
            togglePopover()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        menu.addItem(menuItem(L10n.t("Open Local Model Launcher", "Local Model Launcher öffnen"), #selector(menuOpenPopover)))
        let toggle = menuItem(
            app.phase.isRunning
                ? L10n.t("Stop Model", "Modell stoppen")
                : L10n.t("Start Model", "Modell starten"),
            #selector(menuToggleEngine)
        )
        toggle.isEnabled = app.canPressPlay
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(menuItem(L10n.t("Settings…", "Einstellungen…"), #selector(menuOpenSettings)))
        menu.addItem(.separator())
        menu.addItem(menuItem(L10n.t("Quit Local Model Launcher", "Local Model Launcher beenden"), #selector(menuQuit)))
        if let button = statusItem.button {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: button)
        }
    }

    private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuOpenPopover() {
        showPopover()
    }

    @objc private func menuToggleEngine() {
        app.toggleEngine()
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Popover

    func showPopover() {
        guard let button = statusItem.button else { return }
        updateContentSize(animated: false)
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
    }

    func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    func closePopover() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
    }

    private func openSettings() {
        closePopover()
        onOpenSettings?()
    }

    private func updateContentSize(animated: Bool) {
        mainView.layoutSubtreeIfNeeded()
        let size = NSSize(width: Theme.windowWidth, height: mainView.preferredContentHeight)
        contentController.preferredContentSize = size
        guard popover.contentSize != size else { return }
        if animated, popover.isShown {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                popover.contentSize = size
            }
        } else {
            popover.contentSize = size
        }
    }

    #if DEBUG
    var contentView: MainContentView { mainView }

    func prepareForSnapshot() {
        // Headless snapshots have no desktop behind the translucent popover,
        // so use an opaque dark backdrop for the image only.
        mainView.layer?.backgroundColor = Theme.background.cgColor
        mainView.render()
        mainView.frame = NSRect(
            x: 0,
            y: 0,
            width: Theme.windowWidth,
            height: mainView.preferredContentHeight
        )
        mainView.needsLayout = true
        mainView.layoutSubtreeIfNeeded()
    }

    func writeOpenCodeForSnapshot() {
        mainView.writeOpenCodeForSnapshot()
    }
    #endif
}
