import Foundation

public struct OpenCodeInstallResult: Equatable, Sendable {
    /// The config file shown to the user (inside ~/.config/opencode).
    public let fileURL: URL
    /// Present when an existing config file was backed up before rewriting it.
    public let backupURL: URL?
    public let createdFile: Bool
    public let replacedExistingProvider: Bool
    /// True when `model` was set to `localstarter/local` because no default was configured.
    public let setAsDefaultModel: Bool
    /// The default model that was configured before this install, if any.
    public let previousModel: String?
    /// True when LocalStarter added the `$schema` key.
    public let addedSchema: Bool
}

public struct OpenCodeUninstallResult: Equatable, Sendable {
    public let fileURL: URL
    public let removedProvider: Bool
    public let deletedFile: Bool
}

/// Remembers exactly what LocalStarter changed so stopping the engine can
/// restore the user's OpenCode configuration.
public struct OpenCodeUndoState: Codable, Equatable, Sendable {
    public let filePath: String
    public let createdFile: Bool
    public let addedSchema: Bool
    public let setDefaultModel: Bool
    public let previousModel: String?

    public init(
        filePath: String,
        createdFile: Bool,
        addedSchema: Bool,
        setDefaultModel: Bool,
        previousModel: String?
    ) {
        self.filePath = filePath
        self.createdFile = createdFile
        self.addedSchema = addedSchema
        self.setDefaultModel = setDefaultModel
        self.previousModel = previousModel
    }

    public init(result: OpenCodeInstallResult) {
        self.init(
            filePath: result.fileURL.resolvingSymlinksInPath().path,
            createdFile: result.createdFile,
            addedSchema: result.addedSchema,
            setDefaultModel: result.setAsDefaultModel,
            previousModel: result.previousModel
        )
    }

    public var fileURL: URL { URL(fileURLWithPath: filePath) }
}

public enum OpenCodeIntegrationStore {
    public static func load(from url: URL) -> OpenCodeUndoState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OpenCodeUndoState.self, from: data)
    }

    public static func save(_ state: OpenCodeUndoState, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    public static func clear(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

public enum OpenCodeInstallError: Error, LocalizedError, Equatable {
    case bothFilesExist(json: URL, jsonc: URL)
    case invalidConfig(URL, String)
    case providersNotObject(URL)
    case writeFailed(URL, String)

    public var errorDescription: String? {
        switch self {
        case .bothFilesExist:
            "Both opencode.json and opencode.jsonc exist. Keep one of them and try again."
        case .invalidConfig(let url, let reason):
            "\(url.lastPathComponent) is not a valid OpenCode config: \(reason)"
        case .providersNotObject(let url):
            "“providers” in \(url.lastPathComponent) is not an object."
        case .writeFailed(let url, let reason):
            "Could not write \(url.path): \(reason)"
        }
    }
}

public enum OpenCodeConfigInstaller {
    /// Global OpenCode configuration directory: `~/.config/opencode`.
    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("opencode", isDirectory: true)
    }

    /// Merges the LocalStarter provider into the global OpenCode config.
    ///
    /// - Uses existing `opencode.json` or `opencode.jsonc` (fails when both exist).
    /// - Creates `opencode.jsonc` when no config exists yet.
    /// - Keeps all other top-level settings and providers.
    /// - Names the OpenCode model entry after the currently selected LocalStarter
    ///   model (`modelName`), while the stable API model ID stays `local`.
    /// - Sets `model` to `localstarter/local` only when no default model is
    ///   configured (unless `setDefaultModelIfMissing` is false).
    /// - Backs up an existing file to `<name>.bak` before rewriting it when
    ///   `createBackup` is true.
    /// - Preserves existing file permissions; new files are created with `0600`.
    public static func install(
        port: Int,
        contextSize: Int,
        modelName: String = OpenCodeConfig.defaultModelName,
        directory: URL? = nil,
        createBackup: Bool = true,
        setDefaultModelIfMissing: Bool = true
    ) throws -> OpenCodeInstallResult {
        let fm = FileManager.default
        let configDirectory = (directory ?? defaultDirectory).standardizedFileURL
        do {
            try fm.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        } catch {
            throw OpenCodeInstallError.writeFailed(configDirectory, error.localizedDescription)
        }

        let jsonURL = configDirectory.appendingPathComponent("opencode.json")
        let jsoncURL = configDirectory.appendingPathComponent("opencode.jsonc")
        let hasJSON = fm.fileExists(atPath: jsonURL.path)
        let hasJSONC = fm.fileExists(atPath: jsoncURL.path)

        if hasJSON && hasJSONC {
            throw OpenCodeInstallError.bothFilesExist(json: jsonURL, jsonc: jsoncURL)
        }

        let existed = hasJSON || hasJSONC
        let targetURL = hasJSON ? jsonURL : jsoncURL
        let resolvedTarget: URL
        if existed,
           let values = try? targetURL.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            resolvedTarget = targetURL.resolvingSymlinksInPath()
        } else {
            resolvedTarget = targetURL
        }

        let originalData: Data?
        if existed {
            do {
                originalData = try Data(contentsOf: resolvedTarget)
            } catch {
                throw OpenCodeInstallError.invalidConfig(resolvedTarget, error.localizedDescription)
            }
        } else {
            originalData = nil
        }

        var root: [String: Any] = [:]
        if let originalData {
            let text = String(decoding: originalData, as: UTF8.self)
            let sanitized = JSONC.strip(text)
            if !sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    guard let parsed = try JSONSerialization.jsonObject(with: Data(sanitized.utf8)) as? [String: Any] else {
                        throw OpenCodeInstallError.invalidConfig(resolvedTarget, "Top-level value must be an object.")
                    }
                    root = parsed
                } catch let error as OpenCodeInstallError {
                    throw error
                } catch {
                    throw OpenCodeInstallError.invalidConfig(resolvedTarget, error.localizedDescription)
                }
            }
        }

        let generatedData = Data(
            OpenCodeConfig.json(port: port, contextSize: contextSize, modelName: modelName).utf8
        )
        guard let generated = try? JSONSerialization.jsonObject(with: generatedData) as? [String: Any],
              let generatedProviders = generated["providers"] as? [String: Any],
              let providerEntry = generatedProviders[OpenCodeConfig.providerID] else {
            throw OpenCodeInstallError.invalidConfig(resolvedTarget, "Could not build the Local Model Launcher provider entry.")
        }

        var providers: [String: Any]
        if let existingProviders = root["providers"] {
            guard let dictionary = existingProviders as? [String: Any] else {
                throw OpenCodeInstallError.providersNotObject(resolvedTarget)
            }
            providers = dictionary
        } else {
            providers = [:]
        }
        let replacedExistingProvider = providers[OpenCodeConfig.providerID] != nil
        providers[OpenCodeConfig.providerID] = providerEntry
        root["providers"] = providers

        let addedSchema = root["$schema"] == nil
        if addedSchema {
            root["$schema"] = OpenCodeConfig.schemaURL
        }

        let previousModel: String? = {
            guard let current = root["model"] as? String,
                  !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return current
        }()

        var setAsDefaultModel = false
        if setDefaultModelIfMissing {
            if root["model"] == nil {
                root["model"] = OpenCodeConfig.modelReference
                setAsDefaultModel = true
            } else if let current = root["model"] as? String,
                      current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                root["model"] = OpenCodeConfig.modelReference
                setAsDefaultModel = true
            }
        }

        let outputData: Data
        do {
            let serialized = try JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            var data = serialized
            data.append(0x0A)
            outputData = data
        } catch {
            throw OpenCodeInstallError.invalidConfig(resolvedTarget, error.localizedDescription)
        }

        let existingPermissions: Int?
        if existed {
            existingPermissions = (try? fm.attributesOfItem(atPath: resolvedTarget.path)[.posixPermissions] as? NSNumber)?.intValue
        } else {
            existingPermissions = nil
        }

        var backupURL: URL?
        if createBackup, let originalData {
            let backup = resolvedTarget.appendingPathExtension("bak")
            do {
                try originalData.write(to: backup, options: .atomic)
                if let existingPermissions {
                    try? fm.setAttributes([.posixPermissions: existingPermissions], ofItemAtPath: backup.path)
                }
            } catch {
                throw OpenCodeInstallError.writeFailed(backup, error.localizedDescription)
            }
            backupURL = backup
        }

        do {
            try outputData.write(to: resolvedTarget, options: .atomic)
            try? fm.setAttributes(
                [.posixPermissions: existingPermissions ?? 0o600],
                ofItemAtPath: resolvedTarget.path
            )
        } catch {
            throw OpenCodeInstallError.writeFailed(resolvedTarget, error.localizedDescription)
        }

        return OpenCodeInstallResult(
            fileURL: targetURL,
            backupURL: backupURL,
            createdFile: !existed,
            replacedExistingProvider: replacedExistingProvider,
            setAsDefaultModel: setAsDefaultModel,
            previousModel: previousModel,
            addedSchema: addedSchema
        )
    }

    /// Undoes an `install` using the recorded state: removes the LocalStarter
    /// provider, restores or removes the default model that LocalStarter set,
    /// and removes the `$schema` key / file that LocalStarter created.
    ///
    /// Other providers and settings that were added in the meantime are kept.
    public static func uninstall(_ undo: OpenCodeUndoState) -> OpenCodeUninstallResult? {
        let fm = FileManager.default
        let fileURL = undo.fileURL
        guard fm.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        let text = String(decoding: data, as: UTF8.self)
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(JSONC.strip(text).utf8)) as? [String: Any] else {
            return nil
        }

        var root = parsed
        var removedProvider = false
        if var providers = root["providers"] as? [String: Any],
           let provider = providers[OpenCodeConfig.providerID] as? [String: Any],
           provider["package"] as? String == OpenCodeConfig.packageName {
            providers.removeValue(forKey: OpenCodeConfig.providerID)
            removedProvider = true
            if providers.isEmpty {
                root.removeValue(forKey: "providers")
            } else {
                root["providers"] = providers
            }
        }

        if undo.addedSchema, root["$schema"] as? String == OpenCodeConfig.schemaURL {
            root.removeValue(forKey: "$schema")
        }

        if undo.setDefaultModel, root["model"] as? String == OpenCodeConfig.modelReference {
            if let previous = undo.previousModel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !previous.isEmpty {
                root["model"] = previous
            } else {
                root.removeValue(forKey: "model")
            }
        }

        return finishRemoval(root: root, fileURL: fileURL, removedProvider: removedProvider)
    }

    /// Best-effort cleanup when no undo state exists (for example a config
    /// written by an older LocalStarter version or after an unclean shutdown).
    /// Only removes a `localstarter` provider that carries LocalStarter's
    /// package marker, plus a default model pointing at it. Leaves unrelated
    /// configs and providers untouched.
    public static func removeManagedProvider(directory: URL? = nil) -> OpenCodeUninstallResult? {
        let fm = FileManager.default
        let configDirectory = (directory ?? defaultDirectory).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: configDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }

        let jsonURL = configDirectory.appendingPathComponent("opencode.json")
        let jsoncURL = configDirectory.appendingPathComponent("opencode.jsonc")
        let hasJSON = fm.fileExists(atPath: jsonURL.path)
        let hasJSONC = fm.fileExists(atPath: jsoncURL.path)
        guard hasJSON != hasJSONC else { return nil }

        let targetURL = hasJSON ? jsonURL : jsoncURL
        let fileURL: URL
        if let values = try? targetURL.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            fileURL = targetURL.resolvingSymlinksInPath()
        } else {
            fileURL = targetURL
        }

        guard let data = try? Data(contentsOf: fileURL),
              let parsed = try? JSONSerialization.jsonObject(
                with: Data(JSONC.strip(String(decoding: data, as: UTF8.self)).utf8)
              ) as? [String: Any] else {
            return nil
        }

        var root = parsed
        guard var providers = root["providers"] as? [String: Any],
              let provider = providers[OpenCodeConfig.providerID] as? [String: Any],
              provider["package"] as? String == OpenCodeConfig.packageName else {
            return nil
        }

        providers.removeValue(forKey: OpenCodeConfig.providerID)
        if providers.isEmpty {
            root.removeValue(forKey: "providers")
        } else {
            root["providers"] = providers
        }
        if root["model"] as? String == OpenCodeConfig.modelReference {
            root.removeValue(forKey: "model")
        }
        if root["$schema"] as? String == OpenCodeConfig.schemaURL, root.count == 1 {
            root.removeValue(forKey: "$schema")
        }

        return finishRemoval(root: root, fileURL: fileURL, removedProvider: true)
    }

    private static func finishRemoval(
        root: [String: Any],
        fileURL: URL,
        removedProvider: Bool
    ) -> OpenCodeUninstallResult? {
        let fm = FileManager.default
        if root.isEmpty {
            do {
                try fm.removeItem(at: fileURL)
            } catch {
                return nil
            }
            return OpenCodeUninstallResult(fileURL: fileURL, removedProvider: removedProvider, deletedFile: true)
        }

        let outputData: Data
        do {
            let serialized = try JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            var data = serialized
            data.append(0x0A)
            outputData = data
        } catch {
            return nil
        }

        let permissions = (try? fm.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? NSNumber)?.intValue
        do {
            try outputData.write(to: fileURL, options: .atomic)
            if let permissions {
                try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
            }
        } catch {
            return nil
        }
        return OpenCodeUninstallResult(fileURL: fileURL, removedProvider: removedProvider, deletedFile: false)
    }
}

/// Minimal JSONC sanitizer: removes comments and trailing commas outside strings
/// so the result can be parsed with `JSONSerialization`.
enum JSONC {
    static func strip(_ text: String) -> String {
        let characters = Array(text)
        var withoutComments = ""
        withoutComments.reserveCapacity(characters.count)

        var index = 0
        var inString = false
        var escaped = false

        while index < characters.count {
            let character = characters[index]

            if inString {
                withoutComments.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                index += 1
                continue
            }

            if character == "\"" {
                inString = true
                withoutComments.append(character)
                index += 1
                continue
            }

            if character == "/", index + 1 < characters.count, characters[index + 1] == "/" {
                index += 2
                while index < characters.count, characters[index] != "\n", characters[index] != "\r" {
                    index += 1
                }
                continue
            }

            if character == "/", index + 1 < characters.count, characters[index + 1] == "*" {
                index += 2
                while index + 1 < characters.count,
                      !(characters[index] == "*" && characters[index + 1] == "/") {
                    if characters[index] == "\n" || characters[index] == "\r" {
                        withoutComments.append(characters[index])
                    }
                    index += 1
                }
                index = min(index + 2, characters.count)
                withoutComments.append(" ")
                continue
            }

            withoutComments.append(character)
            index += 1
        }

        let cleaned = Array(withoutComments)
        var result = ""
        result.reserveCapacity(cleaned.count)

        index = 0
        inString = false
        escaped = false

        while index < cleaned.count {
            let character = cleaned[index]

            if inString {
                result.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                index += 1
                continue
            }

            if character == "\"" {
                inString = true
                result.append(character)
                index += 1
                continue
            }

            if character == "," {
                var lookahead = index + 1
                while lookahead < cleaned.count, cleaned[lookahead].isWhitespace {
                    lookahead += 1
                }
                if lookahead < cleaned.count, cleaned[lookahead] == "}" || cleaned[lookahead] == "]" {
                    index += 1
                    continue
                }
            }

            result.append(character)
            index += 1
        }

        if result.first == "\u{FEFF}" {
            result.removeFirst()
        }
        return result
    }
}
