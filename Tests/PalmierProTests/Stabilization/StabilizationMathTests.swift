import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import PalmierPro

@Suite struct StabilizationMathTests {
    private func close(_ a: Double, _ b: Double, _ tol: Double = 1e-9) -> Bool { abs(a - b) <= tol }

    @Test func similarityInverseComposesToIdentity() {
        let m = Similarity(.init(tx: 0.03, ty: -0.02, angle: 0.05, logScale: 0.01))
        let id = m.composed(after: m.inverse)
        #expect(close(id.ar, 1) && close(id.ai, 0) && close(id.tx, 0) && close(id.ty, 0))
    }

    @Test func ciTransformOfTranslationMovesPixelsWithYFlipped() {
        let shift = Similarity(ar: 1, ai: 0, tx: 0.1, ty: 0.1)
        let t = shift.ciTransform(width: 1920, height: 1080)
        let p = CGPoint(x: 960, y: 540).applying(t)
        #expect(abs(p.x - 1068) < 1e-6)
        #expect(abs(p.y - 432) < 1e-6)
    }

    @Test func fitterRecoversCameraMotionDespiteMovingSubject() throws {
        let truth = Similarity(.init(tx: 0.012, ty: -0.006, angle: 0.01, logScale: 0.004))
        var points: [CameraMotionFitter.Correspondence] = []
        for i in 0..<20 {
            for j in 0..<12 {
                let x = Double(i) / 19 * 1.6 - 0.8, y = Double(j) / 11 - 0.5
                var (x1, y1) = truth.apply(x: x, y: y)
                if i >= 8, i < 12, j >= 4, j < 8 { x1 += 0.08; y1 += 0.03 }
                points.append(.init(x0: x, y0: y, x1: x1, y1: y1))
            }
        }
        let fit = try #require(CameraMotionFitter.fit(points))
        #expect(close(fit.motion.tx, truth.tx, 1e-6))
        #expect(close(fit.motion.ty, truth.ty, 1e-6))
        #expect(close(fit.motion.angle, truth.angle, 1e-6))
        #expect(fit.confidence > 0.9 && fit.confidence < 1)
    }

    @Test func requiredZoomIsOneForIdentityAndGrowsWithShift() {
        #expect(close(StabilizationPathSolver.requiredZoom(.identity, aspect: 16 / 9), 1))
        let shifted = Similarity(ar: 1, ai: 0, tx: 0.05, ty: 0)
        // Half-height 0.5 → a 0.05 horizontal shift on a 16:9 frame needs (8/9)/(8/9 - 0.05).
        let expected = (8.0 / 9) / (8.0 / 9 - 0.05)
        #expect(close(StabilizationPathSolver.requiredZoom(shifted, aspect: 16 / 9), expected, 1e-9))
    }

    private func jitteryAnalysis(frames: Int = 240, pan: Double = 0.002) -> StabilizationAnalysis {
        var rng = SplitMix64(seed: 7)
        let motions = (0..<frames).map { i -> Similarity in
            guard i > 0 else { return .identity }
            let shake = { (Double(rng.next() % 1000) / 1000 - 0.5) * 0.01 }
            return Similarity(.init(tx: pan + shake(), ty: shake(), angle: shake() * 0.5, logScale: 0))
        }
        return StabilizationAnalysis(
            aspect: 16 / 9, sourceTimescale: 30_000,
            frameTimes: (0..<frames).map { Double($0) / 30 },
            motions: motions,
            confidences: Array(repeating: 1, count: frames)
        )
    }

    /// Residual frame-to-frame motion of the stabilized output, in frame heights.
    private func outputJitter(_ analysis: StabilizationAnalysis, _ plan: StabilizationPlan) -> Double {
        let path = StabilizationPathSolver.cameraPath(analysis.motions, confidences: analysis.confidences,
                                                      through: analysis.motions.count - 1)
        let base = analysis.frameTimes.firstIndex(of: plan.frameTimes[0])!
        let centers = plan.warps.indices.map { i -> (Double, Double) in
            let view = plan.warps[i].composed(after: Similarity(path[base + i]))
            return (view.tx, view.ty)
        }
        let steps = zip(centers.dropFirst(), centers).map { abs($0.0 - $1.0) + abs($0.1 - $1.1) }
        let accel = zip(steps.dropFirst(), steps).map { abs($0 - $1) }
        return accel.reduce(0, +) / Double(accel.count)
    }

    @Test func smoothModeReducesJitterWithinCropLimit() throws {
        let analysis = jitteryAnalysis()
        let identityPlan = StabilizationPlan(frameTimes: analysis.frameTimes,
                                             warps: Array(repeating: .identity, count: analysis.frameTimes.count), zoom: 1)
        let plan = try #require(StabilizationPathSolver.plan(
            analysis: analysis, settings: Stabilization(smoothness: 0.5, cropLimit: 0.2), sourceRange: 0...8))
        #expect(outputJitter(analysis, plan) < outputJitter(analysis, identityPlan) * 0.3)
        #expect(plan.zoom >= 1 && plan.zoom <= 1 / (1 - 0.2) + 1e-9)
    }

    @Test func cropLimitCapsZoom() throws {
        let analysis = jitteryAnalysis(pan: 0.01)
        let plan = try #require(StabilizationPathSolver.plan(
            analysis: analysis, settings: Stabilization(mode: .locked, cropLimit: 0.05), sourceRange: 0...8))
        #expect(plan.zoom <= 1 / 0.95 + 1e-9)
    }

    @Test func lockedModeHoldsFramingStill() throws {
        let analysis = jitteryAnalysis(pan: 0)
        let plan = try #require(StabilizationPathSolver.plan(
            analysis: analysis, settings: Stabilization(mode: .locked, cropLimit: 0.4), sourceRange: 0...8))
        let path = StabilizationPathSolver.cameraPath(analysis.motions, confidences: analysis.confidences,
                                                      through: analysis.motions.count - 1)
        let views = plan.warps.indices.map { plan.warps[$0].composed(after: Similarity(path[$0])) }
        let spread = views.map(\.tx).max()! - views.map(\.tx).min()!
        #expect(spread < 1e-9)
    }

    @Test func planCoversOnlyTheClipSourceRange() throws {
        let analysis = jitteryAnalysis()
        let plan = try #require(StabilizationPathSolver.plan(
            analysis: analysis, settings: Stabilization(), sourceRange: 2...3))
        #expect(plan.frameTimes.first! >= 2 - 0.04 && plan.frameTimes.last! <= 3 + 0.04)
        #expect(plan.warp(atSourceSeconds: 2.5) == plan.warps[plan.frameTimes.firstIndex { abs($0 - 2.5) < 0.017 }!])
    }

    @Test(arguments: [1, 2, 15, 29, 300])
    func warpFollowsTheSourceFrameOnScreenWhenRatesDiffer(timelineFrame: Int) {
        let sourceTimes = (0..<400).map { Double($0) * 1001 / 30000 }
        let warps = sourceTimes.indices.map { Similarity(ar: 1, ai: 0, tx: Double($0), ty: 0) }
        let plan = StabilizationPlan(frameTimes: sourceTimes, warps: warps, zoom: 1)
        let t = Double(timelineFrame) / 30
        let shown = sourceTimes.lastIndex { $0 <= t }!
        #expect(plan.warp(atSourceSeconds: t).tx == Double(shown))
    }

    @Test func sourceSecondsRoundsTrimToTheSourceTimescale() {
        let clip = Fixtures.clip(start: 10, duration: 30, trimStart: 7)
        let expected = CMTime(seconds: 7.0 / 30, preferredTimescale: 600).seconds + 5.0 / 30
        #expect(clip.sourceSeconds(atTimelineFrame: 15, fps: 30, sourceTimescale: 600) == expected)
    }

    @Test func malformedAnalysisProducesNoPlan() {
        var analysis = jitteryAnalysis()
        analysis.confidences.removeLast()
        #expect(StabilizationPathSolver.plan(analysis: analysis, settings: Stabilization(), sourceRange: 0...1) == nil)
    }

    @Test func settingsDecodeClampsOutOfRangeValues() throws {
        let json = #"{"mode":"locked","smoothness":4,"cropLimit":-1}"#
        let s = try JSONDecoder().decode(Stabilization.self, from: Data(json.utf8))
        #expect(s == Stabilization(mode: .locked, smoothness: 1, cropLimit: 0))
    }

    @Test(arguments: [0, 1, 3, 40])
    func minimumFilterMatchesNaiveWindowMinimum(radius: Int) {
        var rng = SplitMix64(seed: UInt64(radius + 1))
        let values = (0..<200).map { _ in Double(rng.next() % 1000) }
        let naive = values.indices.map { i in
            values[max(0, i - radius)...min(values.count - 1, i + radius)].min()!
        }
        #expect(StabilizationPathSolver.minimumFilter(values, radius: radius) == naive)
    }

    @Test func gaussianKeepsConstantsAndRemovesAlternatingJitter() {
        let constant = StabilizationPathSolver.gaussian(Array(repeating: 2.5, count: 50), sigma: 6)
        #expect(constant.allSatisfy { abs($0 - 2.5) < 1e-12 })
        let jitter = (0..<200).map { $0 % 2 == 0 ? 1.0 : -1.0 }
        let smoothed = StabilizationPathSolver.gaussian(jitter, sigma: 4)
        #expect(smoothed[20..<180].allSatisfy { abs($0) < 0.05 })
    }
}
