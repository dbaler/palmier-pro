import CryptoKit
import Foundation

/// Disk cache of motion analyses, keyed by file identity so a replaced file is re-analyzed.
/// Synchronous; callers run it off the main actor.
enum StabilizationStore {
    static let directory = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(Log.subsystem)/Stabilization", isDirectory: true)

    static func key(for url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        let identity = "v\(StabilizationAnalysis.currentVersion)|\(url.path)|\(mtime.timeIntervalSince1970)|\(size)"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    static func load(key: String, in directory: URL = directory) -> StabilizationAnalysis? {
        guard let data = try? Data(contentsOf: fileURL(key, in: directory)),
              let analysis = try? PropertyListDecoder().decode(StabilizationAnalysis.self, from: data),
              analysis.isWellFormed else { return nil }
        return analysis
    }

    static func save(_ analysis: StabilizationAnalysis, key: String, in directory: URL = directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(analysis).write(to: fileURL(key, in: directory), options: .atomic)
    }

    private static func fileURL(_ key: String, in directory: URL) -> URL {
        directory.appendingPathComponent("\(key).stab")
    }
}
