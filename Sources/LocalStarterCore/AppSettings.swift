import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public static let defaultPort = 12345
    public static let defaultContextSize = 16384
    public static let contextOptions = [8192, 16384, 32768, 65536]

    public var libraryFolders: [String]
    public var selectedModelID: String?
    public var port: Int
    public var contextSize: Int

    public init(
        libraryFolders: [String] = [],
        selectedModelID: String? = nil,
        port: Int = AppSettings.defaultPort,
        contextSize: Int = AppSettings.defaultContextSize
    ) {
        self.libraryFolders = libraryFolders
        self.selectedModelID = selectedModelID
        self.port = port
        self.contextSize = contextSize
    }

    public var portIsValid: Bool { (1024...65535).contains(port) }

    /// Falls back to defaults for missing or invalid fields.
    public static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        var settings = decoded
        if !settings.portIsValid { settings.port = defaultPort }
        if settings.contextSize < 1024 { settings.contextSize = defaultContextSize }
        settings.libraryFolders = Array(Set(settings.libraryFolders)).sorted()
        return settings
    }

    public func save(to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

public enum AppPaths {
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        return base.appendingPathComponent("LocalStarter", isDirectory: true)
    }

    public static var settingsURL: URL { supportDirectory.appendingPathComponent("settings.json") }
    public static var engineRecordURL: URL { supportDirectory.appendingPathComponent("engine.json") }
    public static var openCodeIntegrationURL: URL { supportDirectory.appendingPathComponent("opencode-integration.json") }
    public static var logURL: URL { supportDirectory.appendingPathComponent("engine.log") }
}
