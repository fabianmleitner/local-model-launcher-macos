import Foundation
import Testing
@testable import LocalStarterCore

private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalStarterTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ root: URL, _ relativePath: String, bytes: [UInt8]) throws {
    let url = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(bytes).write(to: url)
}

private func writeGGUF(_ root: URL, _ relativePath: String, payload: [UInt8] = [1, 2, 3, 4]) throws {
    var bytes = Array("GGUF".utf8)
    bytes += [3, 0, 0, 0] // version 3, little endian
    bytes += payload
    try write(root, relativePath, bytes: bytes)
}

private func writeMLX(_ root: URL, _ folder: String, sharded: Bool = true) throws {
    let config = #"{"model_type":"qwen3","quantization":{"bits":4}}"#
    try write(root, "\(folder)/config.json", bytes: Array(config.utf8))
    try write(root, "\(folder)/tokenizer.json", bytes: Array("{}".utf8))
    try write(root, "\(folder)/model.safetensors", bytes: [UInt8](repeating: 7, count: 32))
    if sharded {
        try write(root, "\(folder)/model-00002-of-00002.safetensors", bytes: [UInt8](repeating: 8, count: 16))
    }
}

@Suite struct ModelScannerTests {
    @Test func findsSingleAndSplitGGUF() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeGGUF(root, "models/Qwen3-8B-Q4_K_M.gguf")
        try writeGGUF(root, "models/other/Qwen3-14B-Q8_0-00001-of-00002.gguf", payload: [9, 9])
        try writeGGUF(root, "models/other/Qwen3-14B-Q8_0-00002-of-00002.gguf", payload: [9, 9])

        let gguf = ModelScanner.scan(root: root).filter { $0.format == .gguf }
        #expect(gguf.count == 2)

        let single = try #require(gguf.first { $0.quantization == "Q4_K_M" })
        #expect(single.displayName == "Qwen3 8B · Q4_K_M")
        #expect(single.sizeBytes == 12)

        let split = try #require(gguf.first { $0.quantization == "Q8_0" })
        #expect(split.displayName == "Qwen3 14B · Q8_0")
        #expect(split.url.lastPathComponent.hasSuffix("00001-of-00002.gguf"))
        #expect(split.sizeBytes == 20)
    }

    @Test func sameSplitNameInDifferentFoldersDoesNotCollide() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeGGUF(root, "a/Model-Q4_K_M-00001-of-00002.gguf")
        try writeGGUF(root, "a/Model-Q4_K_M-00002-of-00002.gguf")
        try writeGGUF(root, "b/Model-Q4_K_M-00001-of-00002.gguf")

        let gguf = ModelScanner.scan(root: root).filter { $0.format == .gguf }
        // Folder b has only one of two shards and must be ignored.
        #expect(gguf.count == 1)
        #expect(gguf.first?.url.deletingLastPathComponent().lastPathComponent == "a")
    }

    @Test func ignoresInvalidIncompleteHiddenAndProjectorFiles() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "bad/not-a-model.gguf", bytes: Array("NOPE".utf8) + [0, 0, 0, 0])
        try writeGGUF(root, "split/Model-Q4_K_M-00001-of-00002.gguf")
        try writeGGUF(root, "partial/Model-Q4_K_M-00001-of-00002.gguf")
        try writeGGUF(root, "complete/Model-Q4_K_M-00001-of-00002.gguf")
        try writeGGUF(root, "complete/Model-Q4_K_M-00002-of-00002.gguf")
        try writeGGUF(root, "proj/mmproj-F16.gguf")
        try writeGGUF(root, ".hidden/Hidden-Q4_K_M.gguf")

        let gguf = ModelScanner.scan(root: root).filter { $0.format == .gguf }
        #expect(gguf.count == 1)
        #expect(gguf.first?.name == "Model")
        #expect(gguf.first?.url.deletingLastPathComponent().lastPathComponent == "complete")

        #expect(ModelScanner.scan(root: root.appendingPathComponent("partial")).isEmpty)
    }

    @Test func findsMLXFolderAndExtractsQuantization() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeMLX(root, "mlx/Qwen3-8B-4bit")

        let models = ModelScanner.scan(root: root)
        #expect(models.count == 1)
        let model = try #require(models.first)
        #expect(model.format == .mlx)
        #expect(model.name == "Qwen3 8B")
        #expect(model.quantization == "4-bit")
        #expect(model.displayName == "Qwen3 8B · 4-bit")
        #expect(model.sizeBytes == 48)
        #expect(model.url.lastPathComponent == "Qwen3-8B-4bit")
    }

    @Test func mlxRequiresWeightsTokenizerAndValidConfig() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeMLX(root, "valid/gemma-3-4b-it-bf16", sharded: false)
        try write(root, "no-weights/config.json", bytes: Array(#"{"model_type":"gemma3"}"#.utf8))
        try write(root, "no-weights/tokenizer.json", bytes: Array("{}".utf8))
        try write(root, "no-tokenizer/config.json", bytes: Array(#"{"model_type":"gemma3"}"#.utf8))
        try write(root, "no-tokenizer/model.safetensors", bytes: [1, 2, 3])
        try write(root, "bad-config/config.json", bytes: Array("not json".utf8))
        try write(root, "bad-config/tokenizer.json", bytes: Array("{}".utf8))
        try write(root, "bad-config/model.safetensors", bytes: [1, 2, 3])

        let models = ModelScanner.scan(root: root)
        #expect(models.count == 1)
        #expect(models.first?.displayName == "Gemma 3 4B Instruct · BF16")
        #expect(models.first?.format == .mlx)
    }

    @Test func deduplicatesAcrossRoots() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeGGUF(root, "models/Qwen3-4B-Q4_K_M.gguf")

        let models = ModelScanner.scan(roots: [root, root.appendingPathComponent("models")])
        #expect(models.count == 1)
        #expect(models.first?.sizeBytes == 12)
    }

    @Test func missingRootReturnsEmpty() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ModelScanner.scan(root: root.appendingPathComponent("does-not-exist")).isEmpty)
    }
}
