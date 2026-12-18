import Foundation
import Testing
@testable import PalmierPro

/// Manual benchmark on real footage. STAB_BENCH=<file>; STAB_EXPORT=<dir> also renders
/// before/after through the export pipeline and measures residual shake in each.
@Suite(.serialized)
@MainActor
struct StabilizationBenchmark {
    nonisolated private static let env = ProcessInfo.processInfo.environment

    @Test(.enabled(if: env["STAB_BENCH"] != nil))
    func analyzeAndExportRealClip() async throws {
        let url = URL(fileURLWithPath: Self.env["STAB_BENCH"]!)
        let start = Date()
        let analysis = try await StabilizationAnalyzer.analyze(url: url)
        let elapsed = Date().timeIntervalSince(start)
        print("BENCH analyze frames=\(analysis.frameTimes.count) secs=\(elapsed) fps=\(Double(analysis.frameTimes.count) / elapsed) lowconf=\(analysis.confidences.filter { $0 < StabilizationPathSolver.minimumConfidence }.count) shake=\(Self.shake(analysis))")

        if let out = Self.env["STAB_OUT"] {
            try JSONEncoder().encode(analysis).write(to: URL(fileURLWithPath: out))
        }
        guard let outDir = Self.env["STAB_EXPORT"] else { return }
        let name = Self.env["STAB_NAME"] ?? url.deletingPathExtension().lastPathComponent
        let seconds = min(Double(Self.env["STAB_SECONDS"] ?? "12") ?? 12, analysis.frameTimes.last ?? 0)
        let settings = Stabilization(
            mode: Stabilization.Mode(rawValue: Self.env["STAB_MODE"] ?? "smooth") ?? .smooth,
            smoothness: Double(Self.env["STAB_SMOOTH"] ?? "0.5") ?? 0.5,
            cropLimit: Double(Self.env["STAB_CROP"] ?? "0.15") ?? 0.15
        )

        var manifest = MediaManifest()
        manifest.entries = [MediaManifestEntry(id: "m", name: name, type: .video, source: .external(absolutePath: url.path),
                                               duration: analysis.frameTimes.last ?? 0)]
        let resolver = MediaResolver(manifest: { manifest }, projectURL: { nil })
        var clip = Fixtures.clip(id: "c", mediaRef: "m", start: 0, duration: Int(seconds * 30))
        var timeline = Fixtures.timeline(tracks: [Fixtures.videoTrack(clips: [clip])])
        let before = URL(fileURLWithPath: outDir).appendingPathComponent("\(name)-before.mp4")
        let after = URL(fileURLWithPath: outDir).appendingPathComponent("\(name)-after.mp4")
        try await export(timeline, resolver: resolver, analyses: [:], to: before)
        clip.stabilization = settings
        timeline = Fixtures.timeline(tracks: [Fixtures.videoTrack(clips: [clip])])
        try await export(timeline, resolver: resolver, analyses: ["m": analysis], to: after)

        let zoom = StabilizationPathSolver.plan(analysis: analysis, settings: settings, sourceRange: 0...seconds)?.zoom ?? 1
        let shakeBefore = Self.shake(try await StabilizationAnalyzer.analyze(url: before))
        let shakeAfter = Self.shake(try await StabilizationAnalyzer.analyze(url: after))
        print("BENCH result name=\(name) mode=\(settings.mode.rawValue) smooth=\(settings.smoothness) zoom=\(zoom) shakeBefore=\(shakeBefore) shakeAfter=\(shakeAfter)")
    }

    @Test(.enabled(if: env["STAB_PLAN_BENCH"] != nil))
    func planTenMinuteClip() {
        let n = 18_000
        var rng = SplitMix64(seed: 1)
        let analysis = StabilizationAnalysis(
            aspect: 16 / 9, sourceTimescale: 30_000,
            frameTimes: (0..<n).map { Double($0) / 30 },
            motions: (0..<n).map { _ in Similarity(ar: 1, ai: 0, tx: Double(rng.next() % 100) / 5000 - 0.01, ty: 0) },
            confidences: Array(repeating: 1, count: n)
        )
        let start = Date()
        let plan = StabilizationPathSolver.plan(analysis: analysis, settings: Stabilization(smoothness: 1, cropLimit: 0.05),
                                                sourceRange: 0...600)
        print("BENCH plan frames=\(plan?.warps.count ?? 0) secs=\(Date().timeIntervalSince(start))")
    }

    private func export(_ timeline: Timeline, resolver: MediaResolver, analyses: [String: StabilizationAnalysis], to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let service = ExportService()
        await service.export(timeline: timeline, resolver: resolver, format: .h264, resolution: .r1080p,
                             stabilizationAnalyses: analyses, outputURL: url)
        #expect(service.error == nil, "\(service.error ?? "")")
    }

    /// RMS of frame-height translation and radian rotation left after removing motion slower than 0.5 s.
    private static func shake(_ analysis: StabilizationAnalysis) -> (translation: Double, rotation: Double) {
        let path = StabilizationPathSolver.cameraPath(analysis.motions, confidences: analysis.confidences,
                                                      through: analysis.motions.count - 1)
        let trend = StabilizationPathSolver.gaussian(path, sigma: 0.5 * analysis.nominalFrameRate)
        let residual = zip(path, trend).map { $0 - $1 }
        let n = Double(max(residual.count, 1))
        let translation = (residual.map { $0.tx * $0.tx + $0.ty * $0.ty }.reduce(0, +) / n).squareRoot()
        let rotation = (residual.map { $0.angle * $0.angle }.reduce(0, +) / n).squareRoot()
        return (translation, rotation)
    }
}
