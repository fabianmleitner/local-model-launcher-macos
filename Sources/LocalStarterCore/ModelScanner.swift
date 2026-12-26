import Foundation

public enum ModelScanner {
    /// Scans all library folders and returns launchable models, deduplicated by
    /// path. Models are sorted case-insensitively by their display name.
    public static func scan(roots: [URL]) -> [LocalModel] {
        var seen = Set<String>()
        var result: [LocalModel] = []

        for root in roots {
            for model in scan(root: root) where seen.insert(model.id).inserted {
                result.append(model)
            }
        }

        return result.sorted {
            let comparison = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return $0.format.rawValue < $1.format.rawValue
        }
    }

    public static func scan(root: URL) -> [LocalModel] {
        let rootURL = root.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return []
        }

        let fm = FileManager()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var filesByDirectory: [URL: [String: Int64]] = [:]
        let rootPath = rootURL.path

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            let directory = url.deletingLastPathComponent().standardizedFileURL
            filesByDirectory[directory, default: [:]][url.lastPathComponent] = Int64(values?.fileSize ?? 0)
        }

        return scanGGUF(filesByDirectory: filesByDirectory, rootPath: rootPath)
            + scanMLX(filesByDirectory: filesByDirectory, rootPath: rootPath)
    }

    // MARK: - GGUF

    private static func scanGGUF(filesByDirectory: [URL: [String: Int64]], rootPath: String) -> [LocalModel] {
        var models: [LocalModel] = []

        for (directory, files) in filesByDirectory {
            var singleFiles: [String] = []
            var splitGroups: [SplitGroupKey: [Int: String]] = [:]

            for name in files.keys {
                guard name.lowercased().hasSuffix(".gguf") else { continue }
                guard !isProjector(name) else { continue }
                if let (key, part) = splitInfo(for: name) {
                    splitGroups[key, default: [:]][part] = name
                } else {
                    singleFiles.append(name)
                }
            }

            for name in singleFiles {
                let url = directory.appendingPathComponent(name)
                guard hasGGUFMagic(url), let size = files[name] else { continue }
                let base = String(name.dropLast(".gguf".count))
                let quant = quantization(inGGUFName: base)
                let metadata = GGUFMetadataReader.readGeneralMetadata(from: url)
                models.append(LocalModel(
                    name: ModelNameFormatter.ggufName(metadata: metadata, fileBase: base),
                    format: .gguf,
                    url: url,
                    sizeBytes: size,
                    rootPath: rootPath,
                    quantization: quant
                ))
            }

            for (key, parts) in splitGroups {
                guard parts.count == key.total,
                      let first = parts[1] else { continue }
                let url = directory.appendingPathComponent(first)
                guard hasGGUFMagic(url) else { continue }
                let totalSize = parts.values.reduce(Int64(0)) { $0 + (files[$1] ?? 0) }
                let quant = quantization(inGGUFName: key.prefix)
                let metadata = GGUFMetadataReader.readGeneralMetadata(from: url)
                models.append(LocalModel(
                    name: ModelNameFormatter.ggufName(metadata: metadata, fileBase: key.prefix),
                    format: .gguf,
                    url: url,
                    sizeBytes: totalSize,
                    rootPath: rootPath,
                    quantization: quant
                ))
            }
        }

        return models
    }

    private struct SplitGroupKey: Hashable {
        let prefix: String
        let total: Int
    }

    private static func splitInfo(for name: String) -> (SplitGroupKey, Int)? {
        let pattern = #"^(.+)-(\d{5})-of-(\d{5})\.gguf$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              match.numberOfRanges == 4,
              let prefixRange = Range(match.range(at: 1), in: name),
              let partRange = Range(match.range(at: 2), in: name),
              let totalRange = Range(match.range(at: 3), in: name),
              let part = Int(name[partRange]),
              let total = Int(name[totalRange]),
              total > 1, part >= 1, part <= total else {
            return nil
        }
        return (SplitGroupKey(prefix: String(name[prefixRange]), total: total), part)
    }

    private static func isProjector(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("mmproj") || lower.contains("projector")
    }

    private static func hasGGUFMagic(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8), data.count == 8 else { return false }
        guard data.prefix(4) == Data("GGUF".utf8) else { return false }
        let version = data.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        let littleEndianVersion = UInt32(littleEndian: version)
        return (1...16).contains(littleEndianVersion)
    }

    private static func quantization(inGGUFName name: String) -> String? {
        let pattern = #"(?i)(?:^|[-_.])((?:IQ\d+_[A-Z0-9_]+)|(?:Q\d+_K(?:_[A-Z]+)?)|(?:Q\d+_\d+)|(?:MXFP4(?:_MOE)?)|(?:BF16|F16|F32))(?=$|[-_.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.matches(in: name, range: range).last,
              let quantRange = Range(match.range(at: 1), in: name) else { return nil }
        return String(name[quantRange]).uppercased()
    }

    // MARK: - MLX

    private static func scanMLX(filesByDirectory: [URL: [String: Int64]], rootPath: String) -> [LocalModel] {
        var models: [LocalModel] = []

        for (directory, files) in filesByDirectory {
            guard files["config.json"] != nil else { continue }
            let safetensorFiles = files.filter { $0.key.lowercased().hasSuffix(".safetensors") }
            guard !safetensorFiles.isEmpty else { continue }
            let hasTokenizer = files["tokenizer.json"] != nil
                || files["tokenizer.model"] != nil
                || files["tokenizer_config.json"] != nil
            guard hasTokenizer else { continue }
            guard isValidJSONObject(directory.appendingPathComponent("config.json")) else { continue }

            let size = safetensorFiles.values.reduce(Int64(0), +)
            let folderName = directory.lastPathComponent
            let quant = quantization(inMLXName: folderName)
            models.append(LocalModel(
                name: ModelNameFormatter.mlxName(directory: directory, folderName: folderName),
                format: .mlx,
                url: directory,
                sizeBytes: size,
                rootPath: rootPath,
                quantization: quant
            ))
        }

        return models
    }

    private static func isValidJSONObject(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) else { return false }
        return object is [String: Any]
    }

    private static func quantization(inMLXName name: String) -> String? {
        let pattern = #"(?i)(?:^|[-_.])(\d+bit|bf16|fp16|f16|f32)(?=$|[-_.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.matches(in: name, range: range).last,
              let quantRange = Range(match.range(at: 1), in: name) else { return nil }
        let raw = String(name[quantRange]).lowercased()
        if raw.hasSuffix("bit"), let number = raw.dropLast(3).last {
            return "\(number)-bit"
        }
        return raw.uppercased()
    }
}
