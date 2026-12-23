import Foundation
import Testing
@testable import PalmierPro

@MainActor
@Suite("Project in-place save")
struct ProjectInPlaceSaveTests {
    private let fm = FileManager.default

    private func makePackage() throws -> URL {
        let package = fm.temporaryDirectory.appendingPathComponent("inplace-\(UUID().uuidString).palmier", isDirectory: true)
        try fm.createDirectory(at: package.appendingPathComponent("media"), withIntermediateDirectories: true)
        try JSONEncoder().encode(ProjectFile(timelines: [Fixtures.timeline()]))
            .write(to: package.appendingPathComponent(Project.timelineFilename))
        try Data(repeating: 7, count: 1_024).write(to: package.appendingPathComponent("media/clip.mov"))
        let chat = package.appendingPathComponent(ChatSessionStore.dirName, isDirectory: true)
        try fm.createDirectory(at: chat, withIntermediateDirectories: true)
        try Data(#"{"other":"format"}"#.utf8).write(to: chat.appendingPathComponent("unreadable.json"))
        try Data("stale".utf8).write(to: chat.appendingPathComponent("stale.txt"))
        return package
    }

    private func identity(_ url: URL) throws -> NSObject? {
        try url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
    }

    private func save(_ document: VideoProject, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            document.save(to: url, ofType: VideoProject.typeIdentifier, for: .saveOperation) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    @Test func saveWritesIntoTheExistingPackageWithoutCopyingMedia() async throws {
        let package = try makePackage()
        defer { try? fm.removeItem(at: package) }
        let packageID = try identity(package)
        let mediaID = try identity(package.appendingPathComponent("media/clip.mov"))
        let document = try await VideoProject.load(from: package)
        document.editorViewModel.timeline.name = "Renamed"

        try await save(document, to: package)

        #expect(try identity(package) == packageID)
        #expect(try identity(package.appendingPathComponent("media/clip.mov")) == mediaID)
        #expect(try VideoProject.readProjectPackage(at: package).projectFile.timelines.first?.name == "Renamed")
        #expect(fm.fileExists(atPath: package.appendingPathComponent("chat/unreadable.json").path))
        #expect(!fm.fileExists(atPath: package.appendingPathComponent("chat/stale.txt").path))
    }
}
