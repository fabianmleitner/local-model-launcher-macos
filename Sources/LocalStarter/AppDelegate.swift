import AppKit
import LocalStarterCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var app: AppModel!
    private var trayController: TrayController!
    private var settingsWindowController: SettingsWindowController?
    private var engineMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        let settingsURL = environment["LOCALSTARTER_SETTINGS_PATH"].map { URL(fileURLWithPath: $0) }
            ?? AppPaths.settingsURL
        let recordURL = environment["LOCALSTARTER_ENGINE_RECORD_PATH"].map { URL(fileURLWithPath: $0) }
            ?? AppPaths.engineRecordURL
        let undoURL: URL
        if let override = environment["LOCALSTARTER_OPENCODE_STATE_PATH"] {
            undoURL = URL(fileURLWithPath: override)
        } else if environment["LOCALSTARTER_OPENCODE_CONFIG_DIR"] != nil {
            undoURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("localstarter-snapshot-opencode-state.json")
        } else {
            undoURL = AppPaths.openCodeIntegrationURL
        }
        app = AppModel(settingsURL: settingsURL, engineRecordURL: recordURL, openCodeUndoURL: undoURL)
        #else
        app = AppModel()
        #endif
        buildMenu()

        trayController = TrayController(app: app)
        trayController.onOpenSettings = { [weak self] in
            self?.openSettings()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .appModelDidChange,
            object: app
        )

        #if DEBUG
        runDebugSnapshotIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        trayController?.showPopover()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        app?.shutdownBlocking()
    }

    @objc private func modelDidChange() {
        if let engineMenuItem {
            engineMenuItem.title = app.phase.isBusy
                ? L10n.t("Stop Engine", "Engine stoppen")
                : L10n.t("Start Engine", "Engine starten")
        }
    }

    // MARK: - Actions

    @objc private func addModelFolder() {
        app.presentAddFolderPanel()
    }

    @objc private func rescanLibrary() {
        app.rescan()
    }

    @objc private func toggleEngineFromMenu() {
        app.toggleEngine()
    }

    @objc private func copyEndpointFromMenu() {
        app.copyEndpoint()
    }

    @objc private func copyOpenCodeFromMenu() {
        app.copyOpenCodeConfig()
    }

    @objc private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(app: app)
        }
        NSApp.activate()
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(addModelFolder), #selector(rescanLibrary):
            return app != nil && !app.phase.isBusy && !app.isScanning
        case #selector(toggleEngineFromMenu):
            menuItem.title = app.phase.isBusy
                ? L10n.t("Stop Engine", "Engine stoppen")
                : L10n.t("Start Engine", "Engine starten")
            return app.canPressPlay
        case #selector(copyEndpointFromMenu):
            return app.phase.isRunning
        case #selector(copyOpenCodeFromMenu), #selector(openSettings):
            return true
        default:
            return true
        }
    }

    // MARK: - Menu

    private func buildMenu() {
        let mainMenu = NSMenu()
        mainMenu.autoenablesItems = true

        // Application menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Local Model Launcher", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: L10n.t("Settings…", "Einstellungen…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Local Model Launcher", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Local Model Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: L10n.t("File", "Datei"))
        let addItem = NSMenuItem(title: L10n.t("Add Model Folder…", "Modellordner hinzufügen…"), action: #selector(addModelFolder), keyEquivalent: "o")
        addItem.target = self
        fileMenu.addItem(addItem)
        let rescanItem = NSMenuItem(title: L10n.t("Rescan Library", "Bibliothek neu einlesen"), action: #selector(rescanLibrary), keyEquivalent: "r")
        rescanItem.keyEquivalentModifierMask = [.command, .shift]
        rescanItem.target = self
        fileMenu.addItem(rescanItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L10n.t("Close Window", "Fenster schließen"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (needed for text fields in Settings and log selection)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.t("Edit", "Bearbeiten"))
        editMenu.addItem(withTitle: L10n.t("Undo", "Widerrufen"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: L10n.t("Redo", "Wiederholen"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.t("Cut", "Ausschneiden"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.t("Copy", "Kopieren"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.t("Paste", "Einsetzen"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.t("Select All", "Alles auswählen"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Engine menu
        let engineMenuItem = NSMenuItem()
        let engineMenu = NSMenu(title: L10n.t("Engine", "Engine"))
        let toggleItem = NSMenuItem(title: L10n.t("Start Engine", "Engine starten"), action: #selector(toggleEngineFromMenu), keyEquivalent: "\r")
        toggleItem.keyEquivalentModifierMask = [.command]
        toggleItem.target = self
        engineMenu.addItem(toggleItem)
        self.engineMenuItem = toggleItem
        engineMenu.addItem(.separator())
        let copyEndpointItem = NSMenuItem(title: L10n.t("Copy API Address", "API-Adresse kopieren"), action: #selector(copyEndpointFromMenu), keyEquivalent: "")
        copyEndpointItem.target = self
        engineMenu.addItem(copyEndpointItem)
        let copyOpenCodeItem = NSMenuItem(title: L10n.t("Copy OpenCode Configuration", "OpenCode-Konfiguration kopieren"), action: #selector(copyOpenCodeFromMenu), keyEquivalent: "")
        copyOpenCodeItem.target = self
        engineMenu.addItem(copyOpenCodeItem)
        engineMenuItem.submenu = engineMenu
        mainMenu.addItem(engineMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.t("Window", "Fenster"))
        windowMenu.addItem(withTitle: L10n.t("Minimize", "Minimieren"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.t("Zoom", "Zoomen"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: L10n.t("Bring All to Front", "Alle nach vorne bringen"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    #if DEBUG
    /// Developer helper for headless UI checks:
    /// LOCALSTARTER_SNAPSHOT=/tmp/main.png (optional: _SETTINGS=1, _LOG=1,
    /// _OPENCODE=1, _WRITE_OPENCODE=1, _STOP=1, _AUTOSTART=1, _HOLD=seconds)
    private func runDebugSnapshotIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LOCALSTARTER_SNAPSHOT"], !path.isEmpty else { return }
        let start = Date()
        let hold = Double(environment["LOCALSTARTER_SNAPSHOT_HOLD"] ?? "") ?? 0
        let stopAfterWrite = environment["LOCALSTARTER_SNAPSHOT_STOP"] == "1"
        var didStartEngine = false
        var didWriteOpenCode = false

        func snapshotView(_ view: NSView, to outputPath: String) {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: outputPath))
        }

        func captureMain(to outputPath: String) {
            trayController.prepareForSnapshot()
            snapshotView(trayController.contentView, to: outputPath)
        }

        func tick() {
            let elapsed = Date().timeIntervalSince(start)
            if !didStartEngine, elapsed > 0.8 {
                didStartEngine = true
                if environment["LOCALSTARTER_SNAPSHOT_AUTOSTART"] == "1" {
                    app.toggleEngine()
                }
            }

            if stopAfterWrite {
                switch app.phase {
                case .running where !didWriteOpenCode:
                    didWriteOpenCode = true
                    app.isIntegrationExpanded = true
                    trayController.writeOpenCodeForSnapshot()
                    app.toggleEngine() // press Stop
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: tick)
                    return
                case .stopped where didWriteOpenCode:
                    app.isIntegrationExpanded = true
                    captureMain(to: path)
                    NSApp.terminate(nil)
                    return
                case .failed, .stopped:
                    if didWriteOpenCode || elapsed > 120 {
                        captureMain(to: path)
                        NSApp.terminate(nil)
                        return
                    }
                default:
                    if elapsed > 120 {
                        captureMain(to: path)
                        NSApp.terminate(nil)
                        return
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: tick)
                return
            }

            let waitingForEngine = environment["LOCALSTARTER_SNAPSHOT_AUTOSTART"] == "1" && didStartEngine
            let engineSettled: Bool
            switch app.phase {
            case .running, .failed: engineSettled = true
            default: engineSettled = false
            }

            let holdElapsed = elapsed > 1.2 + hold
            guard holdElapsed, !waitingForEngine || engineSettled || elapsed > 120 + hold else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: tick)
                return
            }

            if environment["LOCALSTARTER_SNAPSHOT_LOG"] == "1" {
                app.isLogExpanded = true
            }
            if environment["LOCALSTARTER_SNAPSHOT_OPENCODE"] == "1" {
                app.isIntegrationExpanded = true
            }
            if environment["LOCALSTARTER_SNAPSHOT_WRITE_OPENCODE"] == "1" {
                trayController.writeOpenCodeForSnapshot()
            }
            captureMain(to: path)
            if environment["LOCALSTARTER_SNAPSHOT_SETTINGS"] == "1" {
                openSettings()
                if let view = settingsWindowController?.window?.contentView {
                    snapshotView(view, to: path + ".settings.png")
                }
            }
            NSApp.terminate(nil)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: tick)
    }
    #endif
}
