import Foundation

enum AgentFileAccessMode: String, CaseIterable, Identifiable, Sendable {
    case readOnly
    case localDisk
    case fullDisk

    static let defaultsKey = "agentFileAccess"
    static let `default`: AgentFileAccessMode = .localDisk

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .readOnly: L10n.key("Read-Only")
        case .localDisk: L10n.key("Local Disk")
        case .fullDisk: L10n.key("Full Disk Access")
        }
    }

    static func current(defaults: UserDefaults = .standard) -> AgentFileAccessMode {
        defaults.string(forKey: defaultsKey).flatMap(AgentFileAccessMode.init(rawValue:)) ?? .default
    }

    func allowsWrite(to location: AgentFileLocation) -> Bool {
        switch self {
        case .readOnly: false
        case .localDisk: location == .localDisk
        case .fullDisk: true
        }
    }
}

enum AgentFileLocation: String, Sendable {
    case localDisk = "local disk"
    case externalDrive = "external drive"
    case networkVolume = "network volume"
    case cloudStorage = "cloud storage"
}

struct AgentFileAccessError: LocalizedError, Sendable {
    let operation: String
    let path: String
    let location: AgentFileLocation
    let mode: AgentFileAccessMode

    var errorDescription: String? {
        switch mode {
        case .readOnly:
            "\(operation): agents can't write files while Settings > Agent > File Access is Read-Only. Ask the user to change it; agents can't."
        case .localDisk, .fullDisk:
            "\(operation): \(path) is on \(location.rawValue), which is read-only for agents while Settings > Agent > File Access is Local Disk. Ask the user to choose Full Disk Access; agents can't."
        }
    }
}

/// Single gate for every file an agent or MCP tool asks the app to write.
enum AgentFileAccess {
    struct VolumeTraits: Equatable, Sendable {
        var isLocal: Bool
        var isInternal: Bool
    }

    @concurrent
    static func authorizeWrite(
        to url: URL,
        operation: String,
        mode: AgentFileAccessMode
    ) async throws {
        let resolved = resolvedURL(url)
        let location = classify(resolved, traits: volumeTraits(of: resolved))
        guard mode.allowsWrite(to: location) else {
            throw AgentFileAccessError(operation: operation, path: resolved.path, location: location, mode: mode)
        }
    }

    /// Collapses "..", then resolves symlinks through the deepest existing ancestor.
    nonisolated static func resolvedURL(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: existing.path), existing.path != "/" {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in missing { resolved.appendPathComponent(component) }
        return resolved.standardizedFileURL
    }

    nonisolated static func classify(
        _ resolved: URL,
        traits: VolumeTraits?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AgentFileLocation {
        let path = resolved.path
        let library = home.resolvingSymlinksInPath().appendingPathComponent("Library").path
        for folder in ["CloudStorage", "Mobile Documents"] {
            let root = library + "/" + folder
            if path == root || path.hasPrefix(root + "/") { return .cloudStorage }
        }
        guard let traits else { return .networkVolume }
        if !traits.isLocal { return .networkVolume }
        return traits.isInternal ? .localDisk : .externalDrive
    }

    nonisolated static func volumeTraits(of resolved: URL) -> VolumeTraits? {
        var probe = resolved
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]),
              let isLocal = values.volumeIsLocal
        else { return nil }
        return VolumeTraits(isLocal: isLocal, isInternal: values.volumeIsInternal ?? false)
    }
}

extension ToolName {
    /// Tools that install new media files inside the open project package.
    var writesIntoProjectPackage: Bool {
        switch self {
        case .importMedia, .captureFrame, .denoiseAudio, .generateVideo, .generateImage, .generateAudio, .upscaleMedia:
            true
        default:
            false
        }
    }
}

extension ToolExecutor {
    func authorizeAgentFileWrite(to url: URL, operation: String) async throws {
        do {
            try await AgentFileAccess.authorizeWrite(to: url, operation: operation, mode: .current())
        } catch let error as AgentFileAccessError {
            throw ToolError(error.errorDescription ?? operation)
        }
    }
}
