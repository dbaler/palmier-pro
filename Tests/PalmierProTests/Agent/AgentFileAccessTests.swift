import Foundation
import Testing
@testable import PalmierPro

@Suite("Agent file access")
struct AgentFileAccessTests {
    @Test(arguments: [
        (AgentFileAccessMode.readOnly, AgentFileLocation.localDisk, false),
        (.readOnly, .externalDrive, false),
        (.readOnly, .networkVolume, false),
        (.readOnly, .cloudStorage, false),
        (.localDisk, .localDisk, true),
        (.localDisk, .externalDrive, false),
        (.localDisk, .networkVolume, false),
        (.localDisk, .cloudStorage, false),
        (.fullDisk, .localDisk, true),
        (.fullDisk, .externalDrive, true),
        (.fullDisk, .networkVolume, true),
        (.fullDisk, .cloudStorage, true),
    ])
    func modeAllowsOnlyItsLocations(mode: AgentFileAccessMode, location: AgentFileLocation, allowed: Bool) {
        #expect(mode.allowsWrite(to: location) == allowed)
    }

    @Test func defaultModeIsLocalDisk() throws {
        let suite = "AgentFileAccessTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AgentFileAccessMode.current(defaults: defaults) == .localDisk)
        defaults.set("bogus", forKey: AgentFileAccessMode.defaultsKey)
        #expect(AgentFileAccessMode.current(defaults: defaults) == .localDisk)
        defaults.set("fullDisk", forKey: AgentFileAccessMode.defaultsKey)
        #expect(AgentFileAccessMode.current(defaults: defaults) == .fullDisk)
    }

    @Test func classifiesVolumesByTraits() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let file = URL(fileURLWithPath: "/Volumes/Drive/out.mp4")
        #expect(AgentFileAccess.classify(file, traits: .init(isLocal: true, isInternal: true), home: home) == .localDisk)
        #expect(AgentFileAccess.classify(file, traits: .init(isLocal: true, isInternal: false), home: home) == .externalDrive)
        #expect(AgentFileAccess.classify(file, traits: .init(isLocal: false, isInternal: false), home: home) == .networkVolume)
        #expect(AgentFileAccess.classify(file, traits: nil, home: home) == .networkVolume)
    }

    @Test(arguments: ["Library/CloudStorage/Dropbox/out.mp4", "Library/Mobile Documents/com~apple~CloudDocs/out.mp4"])
    func cloudFoldersAreCloudStorageOnInternalDisk(relative: String) {
        let home = URL(fileURLWithPath: "/Users/tester")
        let file = home.appendingPathComponent(relative)
        let traits = AgentFileAccess.VolumeTraits(isLocal: true, isInternal: true)
        #expect(AgentFileAccess.classify(file, traits: traits, home: home) == .cloudStorage)
    }

    @Test func homeDocumentsStaysLocalDisk() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let traits = AgentFileAccess.VolumeTraits(isLocal: true, isInternal: true)
        let file = home.appendingPathComponent("Documents/Palmier Pro/Reel.palmier")
        #expect(AgentFileAccess.classify(file, traits: traits, home: home) == .localDisk)
    }

    @Test func symlinkAndDotDotResolveIntoCloudStorage() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let cloud = home.appendingPathComponent("Library/CloudStorage/Drive")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("exports")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: cloud)

        let requested = URL(fileURLWithPath: link.path + "/../exports/new/out.mp4")
        let resolved = AgentFileAccess.resolvedURL(requested)
        #expect(resolved.path == cloud.resolvingSymlinksInPath().appendingPathComponent("new/out.mp4").path)
        let traits = AgentFileAccess.VolumeTraits(isLocal: true, isInternal: true)
        #expect(AgentFileAccess.classify(resolved, traits: traits, home: home) == .cloudStorage)
    }

    @Test func localTemporaryFolderFollowsMode() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("out.mp4")
        try await AgentFileAccess.authorizeWrite(to: target, operation: "export_project", mode: .localDisk)
        try await AgentFileAccess.authorizeWrite(to: target, operation: "export_project", mode: .fullDisk)
        await #expect(throws: AgentFileAccessError.self) {
            try await AgentFileAccess.authorizeWrite(to: target, operation: "export_project", mode: .readOnly)
        }
    }

    @Test func errorNamesTheSetting() {
        let error = AgentFileAccessError(
            operation: "export_project", path: "/Volumes/NAS/out.mp4", location: .networkVolume, mode: .localDisk)
        let message = error.errorDescription ?? ""
        #expect(message.contains("Settings > Agent > File Access"))
        #expect(message.contains("network volume"))
    }

    @Test func packageWritingToolsAreGated() {
        #expect(ToolName.captureFrame.writesIntoProjectPackage)
        #expect(ToolName.importMedia.writesIntoProjectPackage)
        #expect(!ToolName.getTimeline.writesIntoProjectPackage)
        #expect(!ToolName.addClips.writesIntoProjectPackage)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentFileAccessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
