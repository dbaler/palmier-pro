import Foundation
import Testing
@testable import PalmierPro

@Suite("Newer project protection")
struct NewerProjectProtectionTests {

    private let fm = FileManager.default

    private func makePackage(extraTimelineField: Bool) throws -> URL {
        let package = fm.temporaryDirectory.appendingPathComponent("newer-\(UUID().uuidString).palmier", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        let file = ProjectFile(timelines: [Fixtures.timeline(fps: FrameRate(nominal: 30, isNTSC: true))])
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(file)) as! [String: Any]
        if extraTimelineField {
            var timelines = object["timelines"] as! [[String: Any]]
            timelines[0]["outputColorSpace"] = "rec709"
            object["timelines"] = timelines
        }
        try JSONSerialization.data(withJSONObject: object).write(to: package.appendingPathComponent(Project.timelineFilename))
        return package
    }

    @Test func scanReportsOutermostDroppedKeys() throws {
        let original = Data(#"{"a":1,"list":[{"keep":1,"extra":{"deep":2}}],"gone":null}"#.utf8)
        let reencoded = Data(#"{"a":1,"list":[{"keep":1}]}"#.utf8)
        #expect(try DroppedFieldScan.keyPaths(original: original, reencoded: reencoded) == ["list[].extra"])
    }

    @Test func ownProjectHasNoDroppedFields() throws {
        let package = try makePackage(extraTimelineField: false)
        defer { try? fm.removeItem(at: package) }
        #expect(try VideoProject.readProjectPackage(at: package).droppedFields.isEmpty)
    }

    @Test func unknownTimelineFieldIsReported() throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        #expect(try VideoProject.readProjectPackage(at: package).droppedFields == ["project.json: timelines[].outputColorSpace"])
    }

    @MainActor
    @Test func saveOverNewerOriginalIsRefusedAndLeavesItUntouched() async throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        let projectJSON = package.appendingPathComponent(Project.timelineFilename)
        let before = try Data(contentsOf: projectJSON)
        let document = try await VideoProject.load(from: package)

        #expect(throws: ProtectedProjectError.self) {
            try document.writeSafely(to: package, ofType: VideoProject.typeIdentifier, for: .saveOperation)
        }
        #expect(try Data(contentsOf: projectJSON) == before)
    }

    @MainActor
    @Test func closingUneditedProtectedProjectSkipsTheSave() async throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        let before = try packageListing(package)
        let document = try await VideoProject.load(from: package)
        document.protectedCloseChoice = { _ in
            Issue.record("Unedited close must not ask")
            return .cancel
        }
        try await document.saveBeforeClosing()
        #expect(try packageListing(package) == before)
    }

    @MainActor
    @Test func cancellingProtectedCloseThrowsUserCancelled() async throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        let document = try await VideoProject.load(from: package)
        document.updateChangeCount(.changeDone)
        document.protectedCloseChoice = { _ in .cancel }
        await #expect(throws: CocoaError.self) { try await document.saveBeforeClosing() }
    }

    @MainActor
    @Test func discardingProtectedCloseLeavesOriginalUntouched() async throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        let before = try packageListing(package)
        let document = try await VideoProject.load(from: package)
        document.updateChangeCount(.changeDone)
        document.protectedCloseChoice = { _ in .discard }
        try await document.saveBeforeClosing()
        #expect(try packageListing(package) == before)
    }

    @MainActor
    @Test func saveAsFromProtectedCloseWritesCompleteCopy() async throws {
        let package = try makePackage(extraTimelineField: true)
        let media = package.appendingPathComponent(Project.mediaDirectoryName, isDirectory: true)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("clip".utf8).write(to: media.appendingPathComponent("clip.mov"))
        let copy = fm.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString).palmier", isDirectory: true)
        defer {
            try? fm.removeItem(at: package)
            try? fm.removeItem(at: copy)
        }
        let before = try packageListing(package)
        let document = try await VideoProject.load(from: package)
        document.updateChangeCount(.changeDone)
        document.protectedCloseChoice = { _ in .saveAs(copy) }
        try await document.saveBeforeClosing()

        #expect(try packageListing(package) == before)
        #expect(document.fileURL?.standardizedFileURL == copy.standardizedFileURL)
        #expect(try Data(contentsOf: copy.appendingPathComponent("media/clip.mov")) == Data("clip".utf8))
        #expect(try VideoProject.readProjectPackage(at: copy).projectFile.timelines.count == 1)
    }

    @MainActor
    @Test func autosaveOfProtectedOriginalIsQuietNoOp() async throws {
        let package = try makePackage(extraTimelineField: true)
        defer { try? fm.removeItem(at: package) }
        let before = try packageListing(package)
        let document = try await VideoProject.load(from: package)
        document.updateChangeCount(.changeDone)
        let error: Error? = await withCheckedContinuation { continuation in
            document.autosave(withImplicitCancellability: false) { continuation.resume(returning: $0) }
        }
        #expect(error == nil)
        #expect(try packageListing(package) == before)
    }

    private func packageListing(_ package: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let enumerator = fm.enumerator(at: package, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else { continue }
            result[url.path] = try Data(contentsOf: url)
        }
        return result
    }

    @MainActor
    @Test func protectedCoordinatorRefusesPackageMutations() async {
        let coordinator = ProjectPackageCoordinator()
        coordinator.protection = ProtectedProjectError(droppedFields: ["project.json: x"])
        #expect(throws: ProtectedProjectError.self) { try coordinator.beginMutation() }
        await #expect(throws: ProtectedProjectError.self) { try await coordinator.performMutation { 1 } }
    }
}
