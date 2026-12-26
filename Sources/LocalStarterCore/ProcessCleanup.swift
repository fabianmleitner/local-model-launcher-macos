import Foundation
#if canImport(Darwin)
import Darwin
#endif

public struct EngineRecord: Codable, Equatable, Sendable {
    public var pid: Int32
    public var executablePath: String
    public var port: Int

    public init(pid: Int32, executablePath: String, port: Int) {
        self.pid = pid
        self.executablePath = executablePath
        self.port = port
    }
}

public enum ProcessCleanup {
    public static func loadRecord(from url: URL) -> EngineRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EngineRecord.self, from: data)
    }

    public static func saveRecord(_ record: EngineRecord, to url: URL) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    public static func removeRecord(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Kills a helper left over from a previous crash, but only when the PID
    /// still belongs to the same executable.
    public static func terminateStaleHelper(recordURL: URL) {
        guard let record = loadRecord(from: recordURL) else { return }
        defer { removeRecord(at: recordURL) }
        guard let path = executablePath(for: record.pid) else { return }
        guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            == URL(fileURLWithPath: record.executablePath).resolvingSymlinksInPath().path else { return }

        kill(record.pid, SIGTERM)
        for _ in 0..<20 {
            usleep(50_000)
            if executablePath(for: record.pid) == nil { return }
        }
        kill(record.pid, SIGKILL)
    }

    public static func executablePath(for pid: Int32) -> String? {
        #if canImport(Darwin)
        guard kill(pid, 0) == 0 || errno == EPERM else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
        #else
        return nil
        #endif
    }
}
