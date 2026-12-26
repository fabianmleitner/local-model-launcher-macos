import Foundation

// MARK: - GGUF metadata

struct GGUFGeneralMetadata: Equatable, Sendable {
    var name: String?
    var basename: String?
    var sizeLabel: String?
    var finetune: String?

    var suggestedName: String? {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        let parts = [basename, sizeLabel, finetune]
            .compactMap { value -> String? in
                guard let value else { return nil }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        return parts.isEmpty ? nil : parts.joined(separator: "-")
    }
}

/// Reads only the leading `general.*` keys of a GGUF header. These keys come
/// before the large tokenizer arrays in standard GGUF files, so this stays fast
/// even for multi-gigabyte models.
enum GGUFMetadataReader {
    static func readGeneralMetadata(from url: URL) -> GGUFGeneralMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16 * 1024 * 1024), data.count >= 24 else { return nil }

        var parser = Parser(data: data)
        guard let magic = parser.readData(count: 4), magic == Data("GGUF".utf8) else { return nil }
        guard let version = parser.readUInt32(), version >= 2, version <= 16 else { return nil }
        guard parser.skip(8) else { return nil } // tensor count
        guard let kvCount = parser.readUInt64() else { return nil }

        var metadata = GGUFGeneralMetadata()
        var sawGeneral = false

        for _ in 0..<min(kvCount, 100_000) {
            guard let key = parser.readString() else { break }
            guard key.hasPrefix("general.") else {
                if sawGeneral { break }
                break
            }
            sawGeneral = true
            guard let type = parser.readUInt32() else { break }

            if type == 8, let value = parser.readString() {
                switch key {
                case "general.name":
                    metadata.name = value
                case "general.basename":
                    metadata.basename = value
                case "general.size_label":
                    metadata.sizeLabel = value
                case "general.finetune":
                    metadata.finetune = value
                default:
                    break
                }
            } else {
                guard parser.skipValue(type: type) else { break }
            }
        }

        return metadata.suggestedName == nil ? nil : metadata
    }

    private struct Parser {
        let data: Data
        var offset = 0

        mutating func readData(count: Int) -> Data? {
            guard count >= 0, offset + count <= data.count else { return nil }
            let slice = data.subdata(in: offset..<(offset + count))
            offset += count
            return slice
        }

        mutating func skip(_ count: Int) -> Bool {
            guard count >= 0, offset + count <= data.count else { return false }
            offset += count
            return true
        }

        mutating func readUInt32() -> UInt32? {
            guard let bytes = readData(count: 4) else { return nil }
            return bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        }

        mutating func readUInt64() -> UInt64? {
            guard let bytes = readData(count: 8) else { return nil }
            return bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        }

        mutating func readString() -> String? {
            guard let length = readUInt64(), length <= UInt64(data.count - offset) else { return nil }
            guard let bytes = readData(count: Int(length)) else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }

        mutating func skipValue(type: UInt32, depth: Int = 0) -> Bool {
            guard depth < 8 else { return false }
            switch type {
            case 0, 1, 7: return skip(1)
            case 2, 3: return skip(2)
            case 4, 5, 6: return skip(4)
            case 10, 11, 12: return skip(8)
            case 8:
                guard let length = readUInt64(), length <= UInt64(data.count - offset) else { return false }
                return skip(Int(length))
            case 9:
                guard let elementType = readUInt32(), let count = readUInt64() else { return false }
                if elementType == 8 {
                    for _ in 0..<count {
                        guard let length = readUInt64(), length <= UInt64(data.count - offset) else { return false }
                        guard skip(Int(length)) else { return false }
                    }
                    return true
                }
                for _ in 0..<count {
                    guard skipValue(type: elementType, depth: depth + 1) else { return false }
                }
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - Display names

/// Turns raw file, folder and README names into readable model names, e.g.
/// `gemma-3-1b-it-4bit` → `Gemma 3 1B Instruct`, or uses a meaningful
/// Markdown title from a model's README when present.
enum ModelNameFormatter {
    private static let tokenMap: [String: String] = [
        "it": "Instruct",
        "instruct": "Instruct",
        "chat": "Chat",
        "base": "Base",
        "coder": "Coder",
        "fast": "Fast",
        "thinking": "Thinking",
        "reasoning": "Reasoning",
        "abliterated": "Abliterated",
        "vision": "Vision",
        "audio": "Audio",
        "moe": "MoE",
        "mini": "Mini",
        "nano": "Nano",
        "pro": "Pro",
        "max": "Max",
        "flash": "Flash",
        "turbo": "Turbo",
        "distill": "Distill",
        "distilled": "Distill",
        "qvq": "QVQ",
    ]

    private static let families: [(prefix: String, name: String)] = [
        ("paligemma", "PaliGemma"),
        ("codegemma", "CodeGemma"),
        ("gemma", "Gemma"),
        ("qwen", "Qwen"),
        ("codellama", "CodeLlama"),
        ("llama", "Llama"),
        ("pixtral", "Pixtral"),
        ("mistral", "Mistral"),
        ("mixtral", "Mixtral"),
        ("deepseek", "DeepSeek"),
        ("smollm", "SmolLM"),
        ("internlm", "InternLM"),
        ("starcoder", "StarCoder"),
        ("nemotron", "Nemotron"),
        ("minimax", "MiniMax"),
        ("granite", "Granite"),
        ("falcon", "Falcon"),
        ("olmo", "OLMo"),
        ("phi", "Phi"),
        ("glm", "GLM"),
        ("lfm", "LFM"),
        ("kimi", "Kimi"),
        ("gpt", "GPT"),
        ("ernie", "Ernie"),
    ]

    private static let genericReadmeTitles: Set<String> = [
        "readme", "model card", "overview", "usage", "introduction", "installation",
        "quick start", "model", "models",
    ]

    static func ggufName(metadata: GGUFGeneralMetadata?, fileBase: String) -> String {
        if let metadataName = metadata?.suggestedName, let readable = humanize(metadataName) {
            return readable
        }
        return humanize(fileBase) ?? fileBase
    }

    static func mlxName(directory: URL, folderName: String) -> String {
        if let title = readmeTitle(in: directory), let readable = humanize(title) {
            return readable
        }
        return humanize(folderName) ?? folderName
    }

    /// Returns a human-readable name, or nil when nothing usable remains.
    static func humanize(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Drop an organization prefix such as "mlx-community/".
        if let slash = text.lastIndex(of: "/"), !text[..<slash].contains(where: { $0.isWhitespace }) {
            text = String(text[text.index(after: slash)...])
        }

        let markerPatterns = [
            #"(?i)(?<![A-Za-z0-9])UD(?=-)"#,
            #"(?i)(?<![A-Za-z0-9])IQ\d+_[A-Za-z0-9_]+(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])Q\d+_K(?:_[A-Za-z0-9]+)?(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])Q\d+_\d+(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])MXFP4(?:_MOE)?(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])(?:BF16|FP16|F16|F32|FP8|INT4|INT8|W4A16|W8A16)(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])\d+BIT(?![A-Za-z0-9])"#,
            #"(?i)(?<![A-Za-z0-9])(?:MLX|GGUF|GGML|SAFETENSORS)(?![A-Za-z0-9])"#,
        ]
        for pattern in markerPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }

        guard let tokenRegex = try? NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:\.[\p{L}\p{N}]+)*"#) else {
            return nil
        }
        let nsText = text as NSString
        let tokens = tokenRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
            .compactMap(formatToken)

        guard !tokens.isEmpty else { return nil }
        return tokens.joined(separator: " ")
    }

    private static func formatToken(_ token: String) -> String? {
        let lower = token.lowercased()
        if ["mlx", "gguf", "ggml", "safetensors", "fp16", "bf16"].contains(lower) {
            return nil
        }
        if let mapped = tokenMap[lower] {
            return mapped
        }

        // Parameter counts: 0.6b → 0.6B, 26b → 26B, a4b → A4B, e4b → E4B.
        if lower.range(of: #"^(?:[ae])?\d+(?:\.\d+)?b$"#, options: .regularExpression) != nil {
            return lower.uppercased()
        }

        // Version suffixes: v2, v1.5.
        if lower.range(of: #"^v\d+(?:\.\d+)?$"#, options: .regularExpression) != nil {
            return "v" + lower.dropFirst()
        }

        // Pure numbers such as "3" or "3.1" stay as they are.
        if lower.range(of: #"^\d+(?:\.\d+)?$"#, options: .regularExpression) != nil {
            return lower
        }

        // Context sizes: 4k → 4K, 128k → 128K.
        if lower.range(of: #"^\d+k$"#, options: .regularExpression) != nil {
            return lower.uppercased()
        }

        for family in families where lower.hasPrefix(family.prefix) {
            let suffix = String(lower.dropFirst(family.prefix.count))
            if suffix.isEmpty || suffix.first?.isNumber == true || suffix.first == "." {
                return family.name + suffix
            }
        }

        // Preserve existing mixed-case names (e.g. TinyLlama, MTP); otherwise
        // capitalize the first letter.
        if token.contains(where: { $0.isUppercase }) {
            return token
        }
        guard let first = token.first else { return nil }
        return first.uppercased() + token.dropFirst()
    }

    /// Reads the first Markdown H1 outside YAML front matter from README.md.
    static func readmeTitle(in directory: URL) -> String? {
        let url = directory.appendingPathComponent("README.md")
        guard let data = try? Data(contentsOf: url),
              data.count <= 512 * 1024,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        let lines = text.components(separatedBy: .newlines)
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
            index += 1
        }
        if index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) == "---" {
            index += 1
            while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "---" {
                index += 1
            }
            index += 1
        }

        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            guard line.hasPrefix("# ") else { continue }

            var title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            title = title.replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
            title = title.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            title = title.replacingOccurrences(of: "**", with: "")
            title = title.replacingOccurrences(of: "`", with: "")
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !title.isEmpty, title.count <= 120 else { return nil }
            guard !genericReadmeTitles.contains(title.lowercased()) else { return nil }
            return humanize(title)
        }
        return nil
    }
}
