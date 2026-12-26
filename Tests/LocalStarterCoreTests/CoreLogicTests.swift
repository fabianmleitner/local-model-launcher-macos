import Foundation
import Testing
import Darwin
@testable import LocalStarterCore

private func makeScratchDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalStarterLogic-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct CoreLogicTests {
    @Test func settingsRoundTripAndFallback() throws {
        let dir = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")

        var settings = AppSettings()
        settings.libraryFolders = ["/tmp/models"]
        settings.selectedModelID = "gguf:/tmp/models/a.gguf"
        settings.port = 12400
        settings.contextSize = 32768
        try settings.save(to: url)
        #expect(AppSettings.load(from: url) == settings)

        let broken = AppSettings(libraryFolders: ["/a", "/a"], selectedModelID: nil, port: 80, contextSize: 10)
        try broken.save(to: url)
        let loaded = AppSettings.load(from: url)
        #expect(loaded.port == AppSettings.defaultPort)
        #expect(loaded.contextSize == AppSettings.defaultContextSize)
        #expect(loaded.libraryFolders == ["/a"])
    }

    @Test func llamaInvocationIsStableAndUsesAliasLocal() {
        let model = LocalModel(
            name: "Qwen3-8B",
            format: .gguf,
            url: URL(fileURLWithPath: "/models/Qwen3-8B-Q4_K_M.gguf"),
            sizeBytes: 5_000_000_000,
            rootPath: "/models",
            quantization: "Q4_K_M"
        )
        let invocation = EngineCommand.invocation(
            for: model,
            helperExecutable: URL(fileURLWithPath: "/app/Helpers/llama/llama-server"),
            port: 12345,
            contextSize: 16384
        )

        #expect(invocation.arguments == [
            "--model", "/models/Qwen3-8B-Q4_K_M.gguf",
            "--host", "127.0.0.1",
            "--port", "12345",
            "--ctx-size", "16384",
            "--alias", "local",
            "--parallel", "1",
            "--n-gpu-layers", "auto",
            "--jinja",
            "--context-shift",
            "--offline",
            "--no-webui",
        ])
    }

    @Test func mlxInvocationUsesSameContract() {
        let model = LocalModel(
            name: "Qwen3-8B",
            format: .mlx,
            url: URL(fileURLWithPath: "/models/Qwen3-8B-4bit"),
            sizeBytes: 4_500_000_000,
            rootPath: "/models",
            quantization: "4-bit"
        )
        let invocation = EngineCommand.invocation(
            for: model,
            helperExecutable: URL(fileURLWithPath: "/app/Helpers/mlx/SwiftLM"),
            port: 12345,
            contextSize: 32768
        )
        #expect(EngineCommand.helperExecutableName(for: .mlx) == "SwiftLM")
        #expect(invocation.arguments == [
            "--model", "/models/Qwen3-8B-4bit",
            "--host", "127.0.0.1",
            "--port", "12345",
            "--ctx-size", "32768",
            "--max-tokens", "8192",
            "--no-vision",
        ])
        #expect(EngineCommand.maxOutputTokens(contextSize: 8192) == 4096)
        #expect(EngineCommand.maxOutputTokens(contextSize: 16384) == 8192)
    }

    @Test func openCodeConfigIsValidJSONWithStableModel() throws {
        let json = OpenCodeConfig.json(port: 12345, contextSize: 16384)
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let providers = try #require(object["providers"] as? [String: Any])
        let localstarter = try #require(providers["localstarter"] as? [String: Any])
        let settings = try #require(localstarter["settings"] as? [String: Any])
        #expect(settings["baseURL"] as? String == "http://127.0.0.1:12345/v1")
        let models = try #require(localstarter["models"] as? [String: Any])
        let model = try #require(models["local"] as? [String: Any])
        let limit = try #require(model["limit"] as? [String: Int])
        #expect(limit["context"] == 16384)
        #expect(limit["output"] == 8192)
        #expect(OpenCodeConfig.providerID == "localstarter")
        #expect(OpenCodeConfig.modelReference == "localstarter/local")
        #expect(OpenCodeConfig.baseURLString(port: 12345) == "http://127.0.0.1:12345/v1")
        #expect(OpenCodeConfig.apiKeyPlaceholder == "local")
    }

    @Test func openCodeConfigUsesActualModelNameAndEscapesIt() throws {
        let names = [
            "Qwen3 8B · 4-bit",
            "Weird \"Model\" \\ Name 7B",
        ]
        for name in names {
            let json = OpenCodeConfig.json(port: 12345, contextSize: 16384, modelName: name)
            let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let providers = try #require(object["providers"] as? [String: Any])
            let provider = try #require(providers["localstarter"] as? [String: Any])
            let models = try #require(provider["models"] as? [String: Any])
            let model = try #require(models["local"] as? [String: Any])
            #expect(model["name"] as? String == name)
            #expect(object["model"] == nil) // default model is added by the installer
        }
    }

    @Test func portCheckerDetectsListener() throws {
        let port = 45871
        #expect(PortChecker.isAvailable(port: port))

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { close(fd) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(bound == 0)
        try #require(listen(fd, 1) == 0)

        #expect(!PortChecker.isAvailable(port: port))
    }

    @Test func memoryAdvisorWarnsAboveSeventyPercent() {
        let memory: UInt64 = 24 * 1024 * 1024 * 1024
        #expect(!MemoryAdvisor.shouldWarn(modelBytes: 8_000_000_000, physicalMemory: memory))
        #expect(MemoryAdvisor.shouldWarn(modelBytes: 19_000_000_000, physicalMemory: memory))
    }

    @Test func staleHelperCleanupOnlyKillsMatchingExecutable() throws {
        let dir = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let recordURL = dir.appendingPathComponent("engine.json")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let pid = process.processIdentifier
        let path = try #require(ProcessCleanup.executablePath(for: pid))

        ProcessCleanup.saveRecord(EngineRecord(pid: pid, executablePath: path, port: 12345), to: recordURL)
        ProcessCleanup.terminateStaleHelper(recordURL: recordURL)
        process.waitUntilExit()
        #expect(!process.isRunning)
        #expect(ProcessCleanup.loadRecord(from: recordURL) == nil)

        // Wrong executable path must not kill the process.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["30"]
        try other.run()
        defer { if other.isRunning { other.terminate() } }
        let otherPID = other.processIdentifier
        ProcessCleanup.saveRecord(EngineRecord(pid: otherPID, executablePath: "/some/other/binary", port: 12345), to: recordURL)
        ProcessCleanup.terminateStaleHelper(recordURL: recordURL)
        usleep(200_000)
        #expect(other.isRunning)
    }
}
