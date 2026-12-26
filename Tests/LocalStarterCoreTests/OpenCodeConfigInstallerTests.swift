import Foundation
import Testing
@testable import LocalStarterCore

private func makeInstallerScratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalStarterOpenCode-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func readObject(_ url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Suite struct OpenCodeConfigInstallerTests {
    @Test func createsJSONCConfigWithDefaultModelAndSafePermissions() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let directory = scratch.appendingPathComponent("nested/opencode", isDirectory: true)

        let result = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: directory)

        #expect(result.fileURL.lastPathComponent == "opencode.jsonc")
        #expect(result.fileURL.deletingLastPathComponent() == directory.standardizedFileURL)
        #expect(result.createdFile)
        #expect(result.backupURL == nil)
        #expect(!result.replacedExistingProvider)
        #expect(result.setAsDefaultModel)

        let root = try readObject(result.fileURL)
        #expect(root["$schema"] as? String == "https://opencode.ai/config.json")
        #expect(root["model"] as? String == "localstarter/local")
        let providers = try #require(root["providers"] as? [String: Any])
        let provider = try #require(providers["localstarter"] as? [String: Any])
        let settings = try #require(provider["settings"] as? [String: Any])
        #expect(settings["baseURL"] as? String == "http://127.0.0.1:12345/v1")
        #expect(settings["apiKey"] as? String == "local")
        let models = try #require(provider["models"] as? [String: Any])
        let model = try #require(models["local"] as? [String: Any])
        let limit = try #require(model["limit"] as? [String: Int])
        #expect(limit["context"] == 16384)
        #expect(limit["output"] == 8192)

        let permissions = try FileManager.default
            .attributesOfItem(atPath: result.fileURL.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
    }

    @Test func mergesIntoExistingJSONAndKeepsUserSettings() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let jsonURL = scratch.appendingPathComponent("opencode.json")
        let original = """
        {
          "$schema": "https://opencode.ai/config.json",
          "model": "anthropic/claude-sonnet-5-5",
          "theme": "system",
          "providers": {
            "openai": { "settings": { "apiKey": "{env:OPENAI_API_KEY}" } }
          }
        }

        """
        try Data(original.utf8).write(to: jsonURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: jsonURL.path)

        let result = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 32768, directory: scratch)

        #expect(result.fileURL == jsonURL)
        #expect(!FileManager.default.fileExists(atPath: scratch.appendingPathComponent("opencode.jsonc").path))
        #expect(!result.createdFile)
        #expect(!result.replacedExistingProvider)
        #expect(!result.setAsDefaultModel)
        let backupURL = try #require(result.backupURL)
        #expect(backupURL.lastPathComponent == "opencode.json.bak")
        #expect(try String(contentsOf: backupURL, encoding: .utf8) == original)

        let root = try readObject(jsonURL)
        #expect(root["model"] as? String == "anthropic/claude-sonnet-5-5")
        #expect(root["theme"] as? String == "system")
        let providers = try #require(root["providers"] as? [String: Any])
        #expect(providers["openai"] != nil)
        let provider = try #require(providers["localstarter"] as? [String: Any])
        let models = try #require(provider["models"] as? [String: Any])
        let limit = try #require((models["local"] as? [String: Any])?["limit"] as? [String: Int])
        #expect(limit["context"] == 32768)

        let permissions = try FileManager.default.attributesOfItem(atPath: jsonURL.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o640)
    }

    @Test func mergesJSONCWithCommentsTrailingCommasAndReplacesExistingProvider() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let jsoncURL = scratch.appendingPathComponent("opencode.jsonc")
        let original = """
        {
          // keep my other providers
          "$schema": "https://opencode.ai/config.json",
          "providers": {
            "localstarter": {
              "settings": { "baseURL": "http://127.0.0.1:1111/v1", },
            },
            "acme": {
              "settings": { "baseURL": "https://gateway.example.com/v1", },
              "note": "https://example.com/a//b, ] not a comment",
            },
          },
          "model": "",
        }

        """
        try Data(original.utf8).write(to: jsoncURL)

        let result = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 32768, directory: scratch)

        #expect(result.fileURL == jsoncURL)
        #expect(result.replacedExistingProvider)
        #expect(result.setAsDefaultModel)
        let backupURL = try #require(result.backupURL)
        #expect(try String(contentsOf: backupURL, encoding: .utf8) == original)

        let root = try readObject(jsoncURL)
        #expect(root["model"] as? String == "localstarter/local")
        let providers = try #require(root["providers"] as? [String: Any])
        let acme = try #require(providers["acme"] as? [String: Any])
        #expect((acme["settings"] as? [String: Any])?["baseURL"] as? String == "https://gateway.example.com/v1")
        #expect(acme["note"] as? String == "https://example.com/a//b, ] not a comment")
        let provider = try #require(providers["localstarter"] as? [String: Any])
        let settings = try #require(provider["settings"] as? [String: Any])
        #expect(settings["baseURL"] as? String == "http://127.0.0.1:12345/v1")
        let models = try #require(provider["models"] as? [String: Any])
        let limit = try #require((models["local"] as? [String: Any])?["limit"] as? [String: Int])
        #expect(limit["context"] == 32768)
        #expect(limit["output"] == 8192)
    }

    @Test func subsequentInstallIsIdempotentApartFromBackup() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let first = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
        let firstData = try Data(contentsOf: first.fileURL)

        let second = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
        let secondData = try Data(contentsOf: second.fileURL)

        #expect(secondData == firstData)
        #expect(second.replacedExistingProvider)
        #expect(!second.setAsDefaultModel)
        #expect(second.backupURL != nil)
    }

    @Test func bothConfigFilesCauseAnErrorWithoutTouchingFiles() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let jsonURL = scratch.appendingPathComponent("opencode.json")
        let jsoncURL = scratch.appendingPathComponent("opencode.jsonc")
        try Data("{}".utf8).write(to: jsonURL)
        try Data("{}".utf8).write(to: jsoncURL)

        do {
            _ = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
            Issue.record("Expected bothFilesExist")
        } catch let error as OpenCodeInstallError {
            guard case .bothFilesExist = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(try String(contentsOf: jsonURL, encoding: .utf8) == "{}")
        #expect(try String(contentsOf: jsoncURL, encoding: .utf8) == "{}")
        #expect(!FileManager.default.fileExists(atPath: jsonURL.appendingPathExtension("bak").path))
    }

    @Test func invalidConfigIsNotOverwritten() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.jsonc")
        let original = "{ this is not json }"
        try Data(original.utf8).write(to: url)

        do {
            _ = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
            Issue.record("Expected invalidConfig")
        } catch let error as OpenCodeInstallError {
            guard case .invalidConfig = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("bak").path))
    }

    @Test func nonObjectProvidersCauseAnErrorWithoutTouchingFile() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.json")
        let original = #"{"providers": ["not", "an", "object"]}"#
        try Data(original.utf8).write(to: url)

        do {
            _ = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
            Issue.record("Expected providersNotObject")
        } catch let error as OpenCodeInstallError {
            guard case .providersNotObject = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("bak").path))
    }

    @Test func installWritesSelectedModelNameIntoTheOpenCodeEntry() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let modelName = "Qwen3 8B · 4-bit"

        let result = try OpenCodeConfigInstaller.install(
            port: 12345,
            contextSize: 16384,
            modelName: modelName,
            directory: scratch
        )
        let root = try readObject(result.fileURL)
        let providers = try #require(root["providers"] as? [String: Any])
        let provider = try #require(providers["localstarter"] as? [String: Any])
        let models = try #require(provider["models"] as? [String: Any])
        let model = try #require(models["local"] as? [String: Any])
        #expect(model["name"] as? String == modelName)
        // The stable reference/default still works with any model display name.
        #expect(root["model"] as? String == "localstarter/local")
    }

    @Test func uninstallDeletesConfigThatLocalStarterCreated() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }

        let install = try OpenCodeConfigInstaller.install(
            port: 12345,
            contextSize: 16384,
            modelName: "Qwen3 8B · 4-bit",
            directory: scratch
        )
        #expect(install.createdFile)
        #expect(install.addedSchema)
        #expect(install.setAsDefaultModel)
        #expect(install.previousModel == nil)
        let undo = OpenCodeUndoState(result: install)

        let removed = try #require(OpenCodeConfigInstaller.uninstall(undo))
        #expect(removed.removedProvider)
        #expect(removed.deletedFile)
        #expect(!FileManager.default.fileExists(atPath: install.fileURL.path))
    }

    @Test func uninstallRestoresExistingConfigAndKeepsPreviousDefaultModel() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.json")
        let original: [String: Any] = [
            "model": "openai/gpt-5",
            "theme": "system",
            "providers": ["openai": ["settings": ["apiKey": "keep-me"]]],
        ]
        try JSONSerialization.data(withJSONObject: original, options: [.prettyPrinted]).write(to: url)

        let install = try OpenCodeConfigInstaller.install(
            port: 12345,
            contextSize: 32768,
            modelName: "Qwen3 0.6B · 4-bit",
            directory: scratch
        )
        #expect(!install.createdFile)
        #expect(install.addedSchema)
        #expect(!install.setAsDefaultModel)
        #expect(install.previousModel == "openai/gpt-5")

        let removed = try #require(OpenCodeConfigInstaller.uninstall(OpenCodeUndoState(result: install)))
        #expect(removed.removedProvider)
        #expect(!removed.deletedFile)

        let root = try readObject(url)
        #expect(root["model"] as? String == "openai/gpt-5")
        #expect(root["theme"] as? String == "system")
        #expect(root["$schema"] == nil)
        let providers = try #require(root["providers"] as? [String: Any])
        #expect(providers["localstarter"] == nil)
        #expect(providers["openai"] != nil)
    }

    @Test func uninstallRemovesDefaultModelAndSchemaThatLocalStarterAdded() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.jsonc")
        let original = #"{"theme":"system","providers":{"acme":{"settings":{"baseURL":"https://example.com/v1"}}}}"#
        try Data(original.utf8).write(to: url)

        let install = try OpenCodeConfigInstaller.install(
            port: 12345,
            contextSize: 16384,
            modelName: "Gemma 3 1B Instruct · 4-bit",
            directory: scratch
        )
        #expect(install.addedSchema)
        #expect(install.setAsDefaultModel)
        _ = try #require(OpenCodeConfigInstaller.uninstall(OpenCodeUndoState(result: install)))

        let root = try readObject(url)
        #expect(root["theme"] as? String == "system")
        #expect(root["model"] == nil)
        #expect(root["$schema"] == nil)
        let providers = try #require(root["providers"] as? [String: Any])
        #expect(providers["localstarter"] == nil)
        #expect(providers["acme"] != nil)
    }

    @Test func uninstallPreservesEditsMadeWhileTheModelWasRunning() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.jsonc")
        try Data(#"{"model":"openai/gpt-5","providers":{"openai":{}}}"#.utf8).write(to: url)

        let install = try OpenCodeConfigInstaller.install(port: 12345, contextSize: 16384, directory: scratch)
        // Simulate the user editing the config while the model is running:
        // change the default model and add another provider.
        var root = try readObject(url)
        root["model"] = "anthropic/claude-sonnet-5-5"
        var providers = try #require(root["providers"] as? [String: Any])
        providers["anthropic"] = ["settings": ["apiKey": "new-key"]]
        root["providers"] = providers
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]).write(to: url)

        _ = try #require(OpenCodeConfigInstaller.uninstall(OpenCodeUndoState(result: install)))

        let updated = try readObject(url)
        #expect(updated["model"] as? String == "anthropic/claude-sonnet-5-5")
        let updatedProviders = try #require(updated["providers"] as? [String: Any])
        #expect(updatedProviders["localstarter"] == nil)
        #expect(updatedProviders["openai"] != nil)
        #expect(updatedProviders["anthropic"] != nil)
        #expect(updated["$schema"] == nil)
    }

    @Test func legacyCleanupRemovesOnlyManagedProviders() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("opencode.jsonc")
        let legacy: [String: Any] = [
            "$schema": OpenCodeConfig.schemaURL,
            "model": "localstarter/local",
            "providers": [
                "localstarter": ["package": OpenCodeConfig.packageName, "models": ["local": ["name": "LocalStarter"]]],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacy, options: [.prettyPrinted]).write(to: url)

        let removed = try #require(OpenCodeConfigInstaller.removeManagedProvider(directory: scratch))
        #expect(removed.removedProvider)
        #expect(removed.deletedFile)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // Configs without our provider are untouched.
        let other = #"{"model":"openai/gpt-5","providers":{"openai":{}}}"#
        try Data(other.utf8).write(to: url)
        #expect(OpenCodeConfigInstaller.removeManagedProvider(directory: scratch) == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == other)

        // Same provider key with a foreign package marker is not ours.
        let foreign = #"{"providers":{"localstarter":{"package":"someone/else"}}}"#
        try Data(foreign.utf8).write(to: url)
        #expect(OpenCodeConfigInstaller.removeManagedProvider(directory: scratch) == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == foreign)
    }

    @Test func undoStateStoreRoundTrip() throws {
        let scratch = try makeInstallerScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("state/opencode-integration.json")
        let state = OpenCodeUndoState(
            filePath: "/tmp/opencode.jsonc",
            createdFile: false,
            addedSchema: true,
            setDefaultModel: true,
            previousModel: "openai/gpt-5"
        )
        OpenCodeIntegrationStore.save(state, to: url)
        #expect(OpenCodeIntegrationStore.load(from: url) == state)
        OpenCodeIntegrationStore.clear(at: url)
        #expect(OpenCodeIntegrationStore.load(from: url) == nil)
    }

    @Test func jsoncSanitizerLeavesStringsIntact() throws {
        let input = #"""
        {
          // line comment with "quotes" and } braces
          "url": "https://example.com/a//b",
          "text": "a, ] still a string, }",
          /* block comment
             spanning lines */
          "list": [1, 2, ],
          "nested": { "x": "escaped \" // not comment", },
        }
        """#
        let sanitized = JSONC.strip(input)
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(sanitized.utf8)) as? [String: Any]
        )
        #expect(object["url"] as? String == "https://example.com/a//b")
        #expect(object["text"] as? String == "a, ] still a string, }")
        #expect(object["list"] as? [Int] == [1, 2])
        let nested = try #require(object["nested"] as? [String: Any])
        #expect(nested["x"] as? String == "escaped \" // not comment")
    }
}
