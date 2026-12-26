import Foundation
import Darwin

public struct EngineInvocation: Equatable, Sendable {
    public let executable: URL
    public let arguments: [String]

    public init(executable: URL, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

public enum EngineCommand {
    /// The model ID is deliberately stable so OpenCode configuration never has
    /// to change when another model is selected in LocalStarter.
    public static let modelID = "local"
    public static let host = "127.0.0.1"

    public static func relativeHelperDirectory(for format: ModelFormat) -> String {
        switch format {
        case .gguf: "llama"
        case .mlx: "mlx"
        }
    }

    public static func helperExecutableName(for format: ModelFormat) -> String {
        switch format {
        case .gguf: "llama-server"
        case .mlx: "SwiftLM"
        }
    }

    /// Server-side generation cap shared with the OpenCode model limits.
    public static func maxOutputTokens(contextSize: Int) -> Int {
        min(8192, max(1024, contextSize / 2))
    }

    public static func baseURL(port: Int) -> URL {
        URL(string: "http://\(host):\(port)/v1")!
    }

    public static func modelsURL(port: Int) -> URL {
        baseURL(port: port).appendingPathComponent("models")
    }

    public static func invocation(
        for model: LocalModel,
        helperExecutable: URL,
        port: Int,
        contextSize: Int
    ) -> EngineInvocation {
        switch model.format {
        case .gguf:
            EngineInvocation(executable: helperExecutable, arguments: [
                "--model", model.url.path,
                "--host", host,
                "--port", String(port),
                "--ctx-size", String(contextSize),
                "--alias", modelID,
                "--parallel", "1",
                "--n-gpu-layers", "auto",
                "--jinja",
                "--context-shift",
                "--offline",
                "--no-webui",
            ])
        case .mlx:
            // SwiftLM (bundled MLX helper). It accepts the stable client model
            // name "local" even though /v1/models reports the loaded path.
            EngineInvocation(executable: helperExecutable, arguments: [
                "--model", model.url.path,
                "--host", host,
                "--port", String(port),
                "--ctx-size", String(contextSize),
                "--max-tokens", String(maxOutputTokens(contextSize: contextSize)),
                "--no-vision",
            ])
        }
    }
}

public enum MemoryAdvisor {
    /// Warn when the model files alone would occupy most of physical memory.
    public static func shouldWarn(modelBytes: Int64, physicalMemory: UInt64) -> Bool {
        guard physicalMemory > 0 else { return false }
        return Double(modelBytes) > Double(physicalMemory) * 0.7
    }
}

public enum PortChecker {
    /// Returns true when a TCP socket can listen on host:port.
    public static func isAvailable(port: Int, host: String = EngineCommand.host) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return false }

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return false }
        return listen(fd, 1) == 0
    }
}
