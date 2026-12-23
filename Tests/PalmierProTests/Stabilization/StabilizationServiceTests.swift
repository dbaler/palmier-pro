import Foundation
import Testing
@testable import PalmierPro

@Suite("StabilizationService")
@MainActor
struct StabilizationServiceTests {
    private struct AnalysisFailed: Error {}

    private actor CallCounter {
        private(set) var count = 0
        func increment() { count += 1 }
    }

    nonisolated private static let analysis = StabilizationAnalysis(
        aspect: 16 / 9, sourceTimescale: 30_000,
        frameTimes: [0, 1.0 / 30],
        motions: [.identity, Similarity(ar: 1, ai: 0, tx: 0.01, ty: 0)],
        confidences: [1, 1]
    )

    private func temporaryMedia() throws -> (directory: URL, media: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StabilizationServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let media = directory.appendingPathComponent("clip.mov")
        try Data([1, 2, 3]).write(to: media)
        return (directory, media)
    }

    @Test func analysisIsCachedOnDiskAndReusedByANewService() async throws {
        let (directory, media) = try temporaryMedia()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("store", isDirectory: true)
        let calls = CallCounter()

        let first = StabilizationService(storeDirectory: store) { _, _ in
            await calls.increment()
            return Self.analysis
        }
        first.requestAnalysis(mediaRef: "m", url: media)
        #expect(await first.analyses(waitingFor: ["m"])["m"] == Self.analysis)

        let second = StabilizationService(storeDirectory: store) { _, _ in
            await calls.increment()
            return Self.analysis
        }
        second.requestAnalysis(mediaRef: "m", url: media)
        #expect(await second.analyses(waitingFor: ["m"])["m"] == Self.analysis)
        #expect(await calls.count == 1)
    }

    @Test func failedAnalysisReportsFailureAndRendersUnstabilized() async throws {
        let (directory, media) = try temporaryMedia()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = StabilizationService(storeDirectory: directory) { _, _ in throw AnalysisFailed() }

        service.requestAnalysis(mediaRef: "m", url: media)

        #expect(await service.analyses(waitingFor: ["m"]).isEmpty)
        #expect(service.statuses["m"] == .failed)
    }

    @Test func cancelledWaiterResumesWhileAnalysisKeepsRunning() async throws {
        let (directory, media) = try temporaryMedia()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = StabilizationService(storeDirectory: directory) { _, _ in
            try await Task.sleep(for: .seconds(3_600))
            return Self.analysis
        }
        service.requestAnalysis(mediaRef: "m", url: media)
        var resumed = false
        let waiter = Task { @MainActor in
            await service.waitForAnalyses(of: ["m"])
            resumed = true
        }
        for _ in 0..<10 { await Task.yield() }

        waiter.cancel()

        #expect(await waitUntil { resumed })
        #expect(service.statuses["m"] == .analyzing(progress: 0))
        service.cancelAll()
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    @Test func repeatedRequestsRunOneAnalysis() async throws {
        let (directory, media) = try temporaryMedia()
        defer { try? FileManager.default.removeItem(at: directory) }
        let calls = CallCounter()
        let service = StabilizationService(storeDirectory: directory) { _, _ in
            await calls.increment()
            return Self.analysis
        }

        service.requestAnalysis(mediaRef: "m", url: media)
        service.requestAnalysis(mediaRef: "m", url: media)
        _ = await service.analyses(waitingFor: ["m"])
        service.requestAnalysis(mediaRef: "m", url: media)

        #expect(await calls.count == 1)
    }

    @Test func cancelAllCommitsNothingAndClearsStatus() async throws {
        let (directory, media) = try temporaryMedia()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = StabilizationService(storeDirectory: directory) { _, _ in
            try await Task.sleep(for: .seconds(3600))
            return Self.analysis
        }

        service.requestAnalysis(mediaRef: "m", url: media)
        service.cancelAll()

        #expect(service.statuses["m"] == nil)
        #expect(await service.analyses(waitingFor: ["m"]).isEmpty)
    }

    @Test func clipStabilizationSurvivesProjectRoundTrip() throws {
        var clip = Fixtures.clip(id: "c", mediaRef: "m", start: 0, duration: 30)
        clip.stabilization = Stabilization(mode: .locked, smoothness: 0.8, cropLimit: 0.25)

        let decoded = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(clip))

        #expect(decoded.stabilization == clip.stabilization)
    }

    @Test func unstabilizedClipOmitsTheKey() throws {
        let clip = Fixtures.clip(id: "c", mediaRef: "m", start: 0, duration: 30)
        let json = String(decoding: try JSONEncoder().encode(clip), as: UTF8.self)
        #expect(!json.contains("stabilization"))
    }
}
