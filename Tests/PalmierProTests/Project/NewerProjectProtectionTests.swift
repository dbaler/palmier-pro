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
    @Test func protectedCoordinatorRefusesPackageMutations() async {
        let coordinator = ProjectPackageCoordinator()
        coordinator.protection = ProtectedProjectError(droppedFields: ["project.json: x"])
        #expect(throws: ProtectedProjectError.self) { try coordinator.beginMutation() }
        await #expect(throws: ProtectedProjectError.self) { try await coordinator.performMutation { 1 } }
    }
}
