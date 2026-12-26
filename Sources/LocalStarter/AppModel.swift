import AppKit
import Foundation
import LocalStarterCore
import Darwin

enum EnginePhase: Equatable {
    case stopped
    case starting(LocalModel)
    case running(LocalModel)
    case stopping(LocalModel)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .starting, .running, .stopping: true
        case .stopped, .failed: false
        }
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var activeModel: LocalModel? {
        switch self {
        case .starting(let model), .running(let model), .stopping(let model): model
        case .stopped, .failed: nil
        }
    }
}

enum BottomPanel {
    case none
    case log
    case integration
}

struct ModelGroup: Identifiable {
    let id: String
    let title: String
    let models: [LocalModel]
}

enum AppAlert: Identifiable {
    case noModels(folderName: String)
    case largeModel(LocalModel)

    var id: String {
        switch self {
        case .noModels(let name): "no-models-\(name)"
        case .largeModel(let model): "large-\(model.id)"
        }
    }
}

extension Notification.Name {
    static let appModelDidChange = Notification.Name("LocalStarter.appModelDidChange")
}

@MainActor
final class AppModel {
    static weak var shared: AppModel?

    private(set) var settings: AppSettings {
        didSet { notify() }
    }
    private(set) var models: [LocalModel] = [] {
        didSet { notify() }
    }
    private(set) var phase: EnginePhase = .stopped {
        didSet { notify() }
    }
    private(set) var logs: String = "" {
        didSet { notify() }
    }
    private(set) var isScanning = false {
        didSet { notify() }
    }
    /// Exactly one optional panel is visible below the status row.
    var bottomPanel: BottomPanel = .none {
        didSet { notify() }
    }
    var alert: AppAlert? {
        didSet { notify() }
    }

    var isLogExpanded: Bool {
        get { bottomPanel == .log }
        set {
            if newValue {
                bottomPanel = .log
            } else if bottomPanel == .log {
                bottomPanel = .none
            }
        }
    }

    var isIntegrationExpanded: Bool {
        get { bottomPanel == .integration }
        set {
            if newValue {
                bottomPanel = .integration
            } else if bottomPanel == .integration {
                bottomPanel = .none
            }
        }
    }

    private var process: Process?
    private var monitorTask: Task<Void, Never>?
    private var logHandle: FileHandle?
    private var logReadHandles: [FileHandle] = []
    private let probeSession: URLSession
    private let settingsURL: URL
    private let engineRecordURL: URL
    private let openCodeUndoURL: URL

    init(
        settingsURL: URL = AppPaths.settingsURL,
        engineRecordURL: URL = AppPaths.engineRecordURL,
        openCodeUndoURL: URL = AppPaths.openCodeIntegrationURL
    ) {
        self.settingsURL = settingsURL
        self.engineRecordURL = engineRecordURL
        self.openCodeUndoURL = openCodeUndoURL
        self.settings = AppSettings.load(from: settingsURL)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1
        configuration.timeoutIntervalForResource = 2
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.connectionProxyDictionary = [:]
        self.probeSession = URLSession(configuration: configuration)

        AppModel.shared = self
        ProcessCleanup.terminateStaleHelper(recordURL: engineRecordURL)
        // No engine is running yet in this process: remove a LocalStarter entry
        // left behind by a crash or by an older app version.
        removeOpenCodeIntegration()
        Task { await self.refreshModels() }
    }

    private func notify() {
        NotificationCenter.default.post(name: .appModelDidChange, object: self)
    }

    // MARK: - Derived state

    var selectedModel: LocalModel? {
        models.first { $0.id == settings.selectedModelID }
    }

    var contextChoices: [Int] {
        Array(Set(AppSettings.contextOptions + [settings.contextSize])).sorted()
    }

    var endpointText: String {
        EngineCommand.baseURL(port: settings.port).absoluteString
    }

    /// Display name written to OpenCode for the currently selected model.
    var openCodeModelName: String {
        selectedModel?.displayName ?? OpenCodeConfig.defaultModelName
    }

    var modelGroups: [ModelGroup] {
        settings.libraryFolders.compactMap { rootPath in
            let grouped = models
                .filter { $0.rootPath == rootPath }
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            guard !grouped.isEmpty else { return nil }
            let url = URL(fileURLWithPath: rootPath)
            let title = url.lastPathComponent.isEmpty ? rootPath : url.lastPathComponent
            return ModelGroup(id: rootPath, title: title, models: grouped)
        }
    }

    var selectorTitle: String {
        if isScanning { return L10n.t("Scanning…", "Scannen…") }
        if let selected = selectedModel { return selected.displayName }
        if models.isEmpty { return L10n.t("Add Model Folder…", "Modellordner hinzufügen…") }
        return L10n.t("Choose Model…", "Modell wählen…")
    }

    var statusText: String {
        switch phase {
        case .stopped:
            if models.isEmpty {
                return L10n.t("No models yet", "Noch keine Modelle")
            }
            return L10n.t("Stopped", "Gestoppt")
        case .starting(let model):
            return L10n.t("Loading \(model.displayName)…", "Lädt \(model.displayName)…")
        case .running:
            return L10n.t("Running · \(endpointText)", "Läuft · \(endpointText)")
        case .stopping:
            return L10n.t("Stopping…", "Wird gestoppt…")
        case .failed(let message):
            return message
        }
    }

    var canPressPlay: Bool {
        switch phase {
        case .stopped, .failed: selectedModel != nil
        case .starting, .running: true
        case .stopping: false
        }
    }

    var playButtonHelp: String {
        switch phase {
        case .starting, .running: L10n.t("Stop engine", "Engine stoppen")
        case .stopping: L10n.t("Stopping…", "Wird gestoppt…")
        case .stopped, .failed: L10n.t("Start engine", "Engine starten")
        }
    }

    // MARK: - Library

    func presentAddFolderPanel() {
        guard !phase.isBusy, !isScanning else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = L10n.t("Add", "Hinzufügen")
        panel.message = L10n.t(
            "Choose a model folder or a parent folder containing model folders.",
            "Wähle einen Modellordner oder einen Überordner mit Modellordnern."
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await addFolder(url) }
    }

    func addFolder(_ rawURL: URL) async {
        guard !phase.isBusy else { return }
        let folder = rawURL.standardizedFileURL
        let path = folder.path

        if settings.libraryFolders.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            await refreshModels()
            return
        }

        isScanning = true
        let found = await Task.detached(priority: .userInitiated) {
            ModelScanner.scan(root: folder)
        }.value
        guard !found.isEmpty else {
            isScanning = false
            alert = .noModels(folderName: folder.lastPathComponent)
            return
        }

        let redundantChildren = settings.libraryFolders.filter { $0.hasPrefix(path + "/") }
        settings.libraryFolders.removeAll { redundantChildren.contains($0) }
        settings.libraryFolders.append(path)
        settings.libraryFolders.sort()
        saveSettings()
        await refreshModels(alreadyScanning: true)
    }

    func refreshModels(alreadyScanning: Bool = false) async {
        guard !phase.isBusy else { return }
        if !alreadyScanning { isScanning = true }
        let roots = settings.libraryFolders.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let scanned = await Task.detached(priority: .userInitiated) {
            ModelScanner.scan(roots: roots)
        }.value

        models = scanned
        isScanning = false

        let selectionIsValid = settings.selectedModelID.map { id in scanned.contains { $0.id == id } } ?? false
        let newSelection = selectionIsValid ? settings.selectedModelID : scanned.first?.id
        if newSelection != settings.selectedModelID {
            settings.selectedModelID = newSelection
            saveSettings()
        }
    }

    func rescan() {
        guard !phase.isBusy, !isScanning else { return }
        Task { await refreshModels() }
    }

    func removeFolder(_ path: String) {
        guard !phase.isBusy else { return }
        settings.libraryFolders.removeAll { $0 == path }
        saveSettings()
        Task { await refreshModels() }
    }

    func select(_ model: LocalModel) {
        guard !phase.isBusy, settings.selectedModelID != model.id else { return }
        settings.selectedModelID = model.id
        saveSettings()
    }

    // MARK: - Settings

    func setPort(_ port: Int) {
        guard !phase.isBusy, (1024...65535).contains(port) else { return }
        settings.port = port
        saveSettings()
    }

    func setContextSize(_ size: Int) {
        guard !phase.isBusy, size >= 1024 else { return }
        settings.contextSize = size
        saveSettings()
    }

    private func saveSettings() {
        try? settings.save(to: settingsURL)
    }

    // MARK: - OpenCode integration lifecycle

    private var openCodeDirectoryOverride: URL? {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["LOCALSTARTER_OPENCODE_CONFIG_DIR"],
           !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return nil
    }

    /// Writes the running model to the OpenCode config and records what changed
    /// so stopping the model can restore the previous configuration.
    /// Returns nil when the model is not running.
    func installOpenCodeIntegration() throws -> OpenCodeInstallResult? {
        guard phase.isRunning else { return nil }

        if let previous = OpenCodeIntegrationStore.load(from: openCodeUndoURL),
           FileManager.default.fileExists(atPath: previous.filePath) {
            // Write already active: update the entry in place. Keep the original
            // undo baseline and do not overwrite the original .bak file.
            let result = try OpenCodeConfigInstaller.install(
                port: settings.port,
                contextSize: settings.contextSize,
                modelName: openCodeModelName,
                directory: openCodeDirectoryOverride,
                createBackup: false,
                setDefaultModelIfMissing: false
            )
            let state = OpenCodeUndoState(
                filePath: result.fileURL.resolvingSymlinksInPath().path,
                createdFile: previous.createdFile,
                addedSchema: previous.addedSchema || result.addedSchema,
                setDefaultModel: previous.setDefaultModel,
                previousModel: previous.previousModel
            )
            OpenCodeIntegrationStore.save(state, to: openCodeUndoURL)
            return result
        }

        OpenCodeIntegrationStore.clear(at: openCodeUndoURL)
        let result = try OpenCodeConfigInstaller.install(
            port: settings.port,
            contextSize: settings.contextSize,
            modelName: openCodeModelName,
            directory: openCodeDirectoryOverride
        )
        OpenCodeIntegrationStore.save(OpenCodeUndoState(result: result), to: openCodeUndoURL)
        return result
    }

    /// Removes the LocalStarter entry again: with recorded state the previous
    /// default model/schema/file is restored; without state (older configs or
    /// after a crash) a managed provider entry is removed safely.
    func removeOpenCodeIntegration() {
        if let undo = OpenCodeIntegrationStore.load(from: openCodeUndoURL) {
            _ = OpenCodeConfigInstaller.uninstall(undo)
            OpenCodeIntegrationStore.clear(at: openCodeUndoURL)
        } else {
            _ = OpenCodeConfigInstaller.removeManagedProvider(directory: openCodeDirectoryOverride)
        }
    }

    // MARK: - Engine

    func toggleEngine() {
        switch phase {
        case .stopped, .failed:
            guard let model = selectedModel else { return }
            let physicalMemory = ProcessInfo.processInfo.physicalMemory
            if MemoryAdvisor.shouldWarn(modelBytes: model.sizeBytes, physicalMemory: physicalMemory) {
                alert = .largeModel(model)
            } else {
                Task { await start(model) }
            }
        case .starting, .running:
            Task { await stop() }
        case .stopping:
            break
        }
    }

    func startAfterConfirmation(_ model: LocalModel) {
        Task { await start(model) }
    }

    private func start(_ model: LocalModel) async {
        guard !phase.isBusy else { return }

        guard PortChecker.isAvailable(port: settings.port) else {
            logs = ""
            appendLog(L10n.t(
                "Port \(settings.port) is already in use by another program.",
                "Port \(settings.port) wird bereits von einem anderen Programm verwendet."
            ) + "\n")
            phase = .failed(L10n.t(
                "Port \(settings.port) is already in use.",
                "Port \(settings.port) ist bereits belegt."
            ))
            isLogExpanded = true
            return
        }

        guard let helper = Self.helperURL(for: model.format) else {
            let detail = L10n.t(
                "The \(model.format.rawValue) engine helper is missing from this build. Run scripts/bootstrap-helpers.sh and rebuild the app.",
                "Der \(model.format.rawValue)-Engine-Helper fehlt in diesem Build. Führe scripts/bootstrap-helpers.sh aus und baue die App neu."
            )
            logs = ""
            appendLog(detail + "\n")
            phase = .failed(detail)
            isLogExpanded = true
            return
        }

        phase = .starting(model)
        logs = ""
        bottomPanel = .none
        openLogFile()

        let invocation = EngineCommand.invocation(
            for: model,
            helperExecutable: helper,
            port: settings.port,
            contextSize: settings.contextSize
        )
        let process = Process()
        process.executableURL = invocation.executable
        process.arguments = invocation.arguments
        process.currentDirectoryURL = helper.deletingLastPathComponent()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        logReadHandles = [stdoutPipe.fileHandleForReading, stderrPipe.fileHandleForReading]
        attachLogHandler(stdoutPipe.fileHandleForReading)
        attachLogHandler(stderrPipe.fileHandleForReading)
        self.process = process

        appendLog("$ \(invocation.executable.path) \(invocation.arguments.joined(separator: " "))\n")

        do {
            try process.run()
        } catch {
            fail(L10n.t("Could not start engine: \(error.localizedDescription)", "Engine konnte nicht gestartet werden: \(error.localizedDescription)"))
            return
        }

        ProcessCleanup.saveRecord(
            EngineRecord(pid: process.processIdentifier, executablePath: helper.path, port: settings.port),
            to: engineRecordURL
        )

        // Wait until the helper answers or exits. Loading a large model can take
        // a long time, so there is no short timeout; the user can always cancel.
        let deadline = Date().addingTimeInterval(15 * 60)
        while Date() < deadline {
            if case .starting = phase {} else { return }
            if !process.isRunning { return }
            if await isEngineReady() {
                if case .starting = phase, process.isRunning {
                    phase = .running(model)
                    startMonitor(for: process, model: model)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
        }

        if case .starting = phase {
            fail(L10n.t("The engine did not become ready in time.", "Die Engine wurde nicht rechtzeitig bereit."))
        }
    }

    private func stop() async {
        guard let process, phase.isBusy, !(phase.isStopping) else { return }
        let model = phase.activeModel
        monitorTask?.cancel()
        monitorTask = nil
        if let model { phase = .stopping(model) }

        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(6)
            while process.isRunning && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }

        cleanupProcess()
        removeOpenCodeIntegration()
        phase = .stopped
    }

    private func startMonitor(for process: Process, model: LocalModel) {
        monitorTask?.cancel()
        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.process === process else { return }
                guard case .running = self.phase else { return }
                if !process.isRunning {
                    self.handleUnexpectedExit(of: process)
                    return
                }
            }
        }
    }

    private func handleUnexpectedExit(of process: Process) {
        guard self.process === process, case .running = phase else { return }
        let code = process.terminationReason == .exit ? process.terminationStatus : -1
        let detail = L10n.t(
            "Engine stopped unexpectedly (exit code \(code)).",
            "Engine wurde unerwartet beendet (Exit-Code \(code))."
        )
        appendLog("\n\(detail)\n")
        cleanupProcess()
        removeOpenCodeIntegration()
        phase = .failed(detail)
        isLogExpanded = true
    }

    private func fail(_ message: String) {
        appendLog("\n\(message)\n")
        cleanupProcess()
        removeOpenCodeIntegration()
        phase = .failed(message)
        isLogExpanded = true
    }

    /// Always terminates the helper before callers remove the OpenCode entry.
    private func cleanupProcess() {
        monitorTask?.cancel()
        monitorTask = nil
        if let process {
            if process.isRunning {
                process.terminate()
                let deadline = Date().addingTimeInterval(2)
                while process.isRunning && Date() < deadline {
                    usleep(50_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    usleep(100_000)
                }
            }
            let path = process.executableURL?.path ?? ""
            if let record = ProcessCleanup.loadRecord(from: engineRecordURL),
               record.pid == process.processIdentifier,
               record.executablePath == path || !path.isEmpty {
                ProcessCleanup.removeRecord(at: engineRecordURL)
            }
        }
        detachLogHandlers()
        process = nil
        try? logHandle?.close()
        logHandle = nil
    }

    /// Called from `applicationWillTerminate`. Blocks briefly so no helper survives
    /// and restores the OpenCode config because the model is no longer running.
    func shutdownBlocking() {
        monitorTask?.cancel()
        monitorTask = nil
        detachLogHandlers()
        if let process {
            if process.isRunning {
                process.terminate()
                let deadline = Date().addingTimeInterval(2)
                while process.isRunning && Date() < deadline {
                    usleep(50_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            let path = process.executableURL?.path ?? ""
            if let record = ProcessCleanup.loadRecord(from: engineRecordURL),
               record.pid == process.processIdentifier,
               record.executablePath == path || !path.isEmpty {
                ProcessCleanup.removeRecord(at: engineRecordURL)
            }
        }
        process = nil
        try? logHandle?.close()
        logHandle = nil
        removeOpenCodeIntegration()
    }

    private func isEngineReady() async -> Bool {
        var request = URLRequest(url: EngineCommand.modelsURL(port: settings.port))
        request.httpMethod = "GET"
        request.timeoutInterval = 1
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (_, response) = try await probeSession.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: - Logging

    private func openLogFile() {
        try? logHandle?.close()
        logHandle = nil
        let url = AppPaths.logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        logHandle = try? FileHandle(forWritingTo: url)
    }

    private func attachLogHandler(_ handle: FileHandle) {
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                // EOF: remove the handler so the monitoring queue does not spin.
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor [weak self] in
                self?.appendLog(text)
            }
        }
    }

    private func detachLogHandlers() {
        for handle in logReadHandles {
            handle.readabilityHandler = nil
        }
        logReadHandles.removeAll()
    }

    private func appendLog(_ text: String) {
        logs += text
        if logs.count > 200_000 {
            logs = String(logs.suffix(200_000))
        }
        if let logHandle {
            try? logHandle.write(contentsOf: Data(text.utf8))
        }
    }

    // MARK: - Copy helpers

    func copyEndpoint() {
        copyToPasteboard(endpointText)
    }

    func copyOpenCodeConfig() {
        copyToPasteboard(OpenCodeConfig.json(
            port: settings.port,
            contextSize: settings.contextSize,
            modelName: openCodeModelName
        ))
    }

    func copyModelReference() {
        copyToPasteboard(OpenCodeConfig.modelReference)
    }

    private func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    // MARK: - Helper lookup

    nonisolated static func helperURL(for format: ModelFormat) -> URL? {
        let directory = EngineCommand.relativeHelperDirectory(for: format)
        let name = EngineCommand.helperExecutableName(for: format)
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent(directory, isDirectory: true)
            .appendingPathComponent(name)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }
}

private extension EnginePhase {
    var isStopping: Bool {
        if case .stopping = self { return true }
        return false
    }
}
