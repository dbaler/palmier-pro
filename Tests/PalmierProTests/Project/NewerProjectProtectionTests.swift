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

    @Test func scanReportsTrackWhoseClipsFailedToDecode() throws {
        let original = Data(#"{"tracks":[{"clips":[{"id":"a"}]},{"clips":[{"id":"b"}]}]}"#.utf8)
        let reencoded = Data(#"{"tracks":[{"clips":[{"id":"a"}]},{"clips":[]}]}"#.utf8)
        #expect(try DroppedFieldScan.keyPaths(original: original, reencoded: reencoded) == ["tracks[].clips[]"])
    }

    @Test func scanReportsFieldLostOnOnlyOneClip() throws {
        let original = Data(#"{"clips":[{"effects":[1]},{"effects":[2]}]}"#.utf8)
        let reencoded = Data(#"{"clips":[{"effects":[1]},{}]}"#.utf8)
        #expect(try DroppedFieldScan.keyPaths(original: original, reencoded: reencoded) == ["clips[].effects"])
    }

    @Test(arguments: [
        (#"{"mediaType":"hologram"}"#, #"{"mediaType":"video"}"#),
        (#"{"muted":true}"#, #"{"muted":false}"#),
        (#"{"speed":2.5}"#, #"{"speed":1}"#),
    ])
    func scanReportsValuesReplacedByDefaults(original: String, reencoded: String) throws {
        #expect(try DroppedFieldScan.keyPaths(original: Data(original.utf8), reencoded: Data(reencoded.utf8)).count == 1)
    }

    @Test func scanAllowsAddedKeysAndTinyNumberDrift() throws {
        let original = Data(#"{"fps":29.97,"name":"A"}"#.utf8)
        let reencoded = Data(#"{"fps":29.97002997002997,"name":"A","added":1}"#.utf8)
        #expect(try DroppedFieldScan.keyPaths(original: original, reencoded: reencoded).isEmpty)
    }

    @Test func legacyBareTimelineIsNotReported() throws {
        let timeline = Fixtures.timeline(tracks: [Fixtures.videoTrack(clips: [Fixtures.clip(start: 0, duration: 30)])])
        let data = try JSONEncoder().encode(timeline)
        let reencoded = try JSONEncoder().encode(try ProjectFile.decode(data))
        #expect(try DroppedFieldScan.keyPaths(original: data, reencoded: reencoded).isEmpty)
    }

    @Test func legacyTransformXYIsNotReported() throws {
        let original = Data(#"{"transform":{"x":0.25,"y":0.5,"width":0.5,"height":0.5}}"#.utf8)
        let reencoded = Data(#"{"transform":{"centerX":0.25,"centerY":0.5,"width":0.5,"height":0.5}}"#.utf8)
        #expect(try DroppedFieldScan.keyPaths(original: original, reencoded: reencoded).isEmpty)
    }

    @Test func unreadableManifestProtectsProject() throws {
        let package = try makePackage(extraTimelineField: false)
        defer { try? fm.removeItem(at: package) }
        try Data("{not json".utf8).write(to: package.appendingPathComponent(Project.manifestFilename))
        #expect(try VideoProject.readProjectPackage(at: package).droppedFields == ["media.json: unreadable"])
    }

    @Test func safeSaveKeepsUnknownFoldersAndUnreadableChats() throws {
        let source = try makePackage(extraTimelineField: false)
        let destination = fm.temporaryDirectory.appendingPathComponent("dest-\(UUID().uuidString).palmier", isDirectory: true)
        defer {
            try? fm.removeItem(at: source)
            try? fm.removeItem(at: destination)
        }
        let snapshots = source.appendingPathComponent("snapshots", isDirectory: true)
        try fm.createDirectory(at: snapshots, withIntermediateDirectories: true)
        try Data("snap".utf8).write(to: snapshots.appendingPathComponent("1.json"))
        let chat = source.appendingPathComponent(ChatSessionStore.dirName, isDirectory: true)
        try fm.createDirectory(at: chat, withIntermediateDirectories: true)
        try Data(#"{"other":"format"}"#.utf8).write(to: chat.appendingPathComponent("old.json"))

        try VideoProject.writeProjectPackage(
            ProjectPackageSnapshot(
                timeline: try Data(contentsOf: source.appendingPathComponent(Project.timelineFilename)),
                manifest: nil, thumbnail: nil, chatSessionFiles: []
            ),
            to: destination,
            sourceURL: source
        )
        #expect(try Data(contentsOf: destination.appendingPathComponent("snapshots/1.json")) == Data("snap".utf8))
        #expect(try Data(contentsOf: destination.appendingPathComponent("chat/old.json")) == Data(#"{"other":"format"}"#.utf8))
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
