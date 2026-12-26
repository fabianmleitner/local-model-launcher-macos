import Foundation
import Testing
@testable import LocalStarterCore

private func namingScratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalStarterNaming-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeFile(_ root: URL, _ relativePath: String, _ data: Data) throws {
    let url = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

private func le32(_ value: UInt32) -> [UInt8] {
    (0..<4).map { UInt8((value >> (8 * UInt32($0))) & 0xff) }
}

private func le64(_ value: UInt64) -> [UInt8] {
    (0..<8).map { UInt8((value >> (8 * UInt64($0))) & 0xff) }
}

private func ggufString(_ string: String) -> [UInt8] {
    let bytes = Array(string.utf8)
    return le64(UInt64(bytes.count)) + bytes
}

private func ggufHeader(kvCount: UInt64) -> [UInt8] {
    Array("GGUF".utf8) + le32(3) + le64(0) + le64(kvCount)
}

private func ggufStringKV(_ key: String, _ value: String) -> [UInt8] {
    ggufString(key) + le32(8) + ggufString(value)
}

private func writeMLXFixture(_ root: URL, folder: String, readme: String? = nil) throws {
    try writeFile(root, "\(folder)/config.json", Data(#"{"model_type":"gemma4"}"#.utf8))
    try writeFile(root, "\(folder)/tokenizer.json", Data("{}".utf8))
    try writeFile(root, "\(folder)/model.safetensors", Data([1, 2, 3, 4]))
    if let readme {
        try writeFile(root, "\(folder)/README.md", Data(readme.utf8))
    }
}

@Suite struct ModelNamingTests {
    @Test func humanizesCommonModelNames() {
        #expect(ModelNameFormatter.humanize("gemma-3-1b-it-4bit") == "Gemma 3 1B Instruct")
        #expect(ModelNameFormatter.humanize("Qwen3-0.6B-4bit") == "Qwen3 0.6B")
        #expect(ModelNameFormatter.humanize("Qwen3-0.6B-Q4_K_M") == "Qwen3 0.6B")
        #expect(ModelNameFormatter.humanize("team-model-7b-fast-mlx-4bit-v2") == "Team Model 7B Fast v2")
        #expect(ModelNameFormatter.humanize("Team-Model-7B-Fast v2") == "Team Model 7B Fast v2")
        #expect(ModelNameFormatter.humanize("mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit") == "Qwen3 Coder 30B A3B Instruct")
        #expect(ModelNameFormatter.humanize("DeepSeek-R1-Distill-Qwen-1.5B") == "DeepSeek R1 Distill Qwen 1.5B")
        #expect(ModelNameFormatter.humanize("Meta-Llama-3.1-8B-Instruct") == "Meta Llama 3.1 8B Instruct")
        #expect(ModelNameFormatter.humanize("gemma-3-1b-it-Q4_K_M.gguf") == "Gemma 3 1B Instruct")
        #expect(ModelNameFormatter.humanize("UD-Q4_K_XL") == nil)
        #expect(ModelNameFormatter.humanize("   ") == nil)
    }

    @Test func ggufUsesGeneralNameMetadata() throws {
        let root = try namingScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = ggufHeader(kvCount: 2)
            + ggufStringKV("general.name", "Gemma 3 1b It")
            + ggufStringKV("general.architecture", "gemma3")
        try writeFile(root, "gemma-3-1b-it-Q4_K_M.gguf", Data(bytes))

        let models = ModelScanner.scan(root: root)
        let model = try #require(models.first)
        #expect(model.name == "Gemma 3 1B Instruct")
        #expect(model.quantization == "Q4_K_M")
        #expect(model.displayName == "Gemma 3 1B Instruct · Q4_K_M")
    }

    @Test func ggufMetadataReaderSkipsNonStringGeneralValues() throws {
        let root = try namingScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let tags = ggufString("general.tags") + le32(9) + le32(8) + le64(2)
            + ggufString("gemma4") + ggufString("mlx")
        let bytes = ggufHeader(kvCount: 4)
            + ggufStringKV("general.name", "Test Model 7B")
            + tags
            + ggufStringKV("general.basename", "ignored-because-name-wins")
            + ggufStringKV("general.architecture", "test")
        let url = root.appendingPathComponent("Test-Model-7B-Q4_K_M.gguf")
        try Data(bytes).write(to: url)

        let metadata = try #require(GGUFMetadataReader.readGeneralMetadata(from: url))
        #expect(metadata.name == "Test Model 7B")
        #expect(ModelNameFormatter.ggufName(metadata: metadata, fileBase: "Test-Model-7B-Q4_K_M") == "Test Model 7B")
    }

    @Test func mlxUsesReadmeTitleBeforeFolderName() throws {
        let root = try namingScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let readme = """
        ---
        license: gemma
        base_model: google/gemma-4-26B-A4B-it
        tags:
          - mlx
          - 4bit
        ---

        # Team Model 7B Instruct

        A compact instruction model for local coding agents.
        """
        try writeMLXFixture(root, folder: "team-model-7b-mlx-4bit", readme: readme)

        let models = ModelScanner.scan(root: root)
        let model = try #require(models.first)
        #expect(model.format == .mlx)
        #expect(model.name == "Team Model 7B Instruct")
        #expect(model.quantization == "4-bit")
        #expect(model.displayName == "Team Model 7B Instruct · 4-bit")
    }

    @Test func genericReadmeTitleFallsBackToFolderName() throws {
        let root = try namingScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeMLXFixture(root, folder: "Qwen3-0.6B-4bit", readme: "# Model Card\n\nSome text.")
        try writeMLXFixture(root, folder: "gemma-3-1b-it-4bit", readme: "# gemma-3-1b-it-4bit\n")

        let names = ModelScanner.scan(root: root).map(\.displayName).sorted()
        #expect(names == ["Gemma 3 1B Instruct · 4-bit", "Qwen3 0.6B · 4-bit"])
    }
}
