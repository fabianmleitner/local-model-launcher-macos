import Foundation

public enum ModelFormat: String, Codable, Hashable, Sendable {
    case gguf = "GGUF"
    case mlx = "MLX"
}

/// One launchable model. For GGUF `url` points at the first (or only) shard,
/// for MLX it points at the model directory.
public struct LocalModel: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let format: ModelFormat
    public let url: URL
    public let sizeBytes: Int64
    public let rootPath: String
    public let quantization: String?

    public init(
        name: String,
        format: ModelFormat,
        url: URL,
        sizeBytes: Int64,
        rootPath: String,
        quantization: String?
    ) {
        let standardized = url.standardizedFileURL
        self.id = "\(format.rawValue.lowercased()):\(standardized.path)"
        self.name = name
        self.format = format
        self.url = standardized
        self.sizeBytes = sizeBytes
        self.rootPath = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        self.quantization = quantization
    }

    /// e.g. "Qwen3-8B · Q4_K_M"
    public var displayName: String {
        guard let quantization, !quantization.isEmpty else { return name }
        return "\(name) · \(quantization)"
    }
}
