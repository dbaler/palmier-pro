import CoreGraphics
import CoreMedia
import Foundation

extension Clip {
    var supportsStabilization: Bool { mediaType == .video && sourceClipType == .video }

    /// Source-media seconds shown at a timeline frame; the trim rounds to the source time scale
    /// exactly as `CompositionBuilder` inserts it.
    func sourceSeconds(atTimelineFrame frame: Int, fps: Int, sourceTimescale: Int32) -> Double {
        guard fps > 0, sourceTimescale > 0 else { return 0 }
        let trim = CMTime(seconds: Double(trimStartFrame) / Double(fps), preferredTimescale: sourceTimescale).seconds
        return trim + Double(frame - startFrame) * speed / Double(fps)
    }

    func sourceSecondsRange(fps: Int, sourceTimescale: Int32) -> ClosedRange<Double> {
        let a = sourceSeconds(atTimelineFrame: startFrame, fps: fps, sourceTimescale: sourceTimescale)
        let b = sourceSeconds(atTimelineFrame: max(startFrame, endFrame - 1), fps: fps, sourceTimescale: sourceTimescale)
        return min(a, b)...max(a, b)
    }

    func stabilizationPlan(analysis: StabilizationAnalysis?, fps: Int) -> LayerStabilization? {
        guard let settings = stabilization, supportsStabilization, let analysis,
              let plan = StabilizationPathSolver.plan(
                analysis: analysis, settings: settings,
                sourceRange: sourceSecondsRange(fps: fps, sourceTimescale: analysis.sourceTimescale))
        else { return nil }
        return LayerStabilization(plan: plan, timelineFPS: fps, sourceTimescale: analysis.sourceTimescale)
    }
}

/// A clip's stabilization as the compositor applies it.
struct LayerStabilization: Sendable, Equatable {
    let plan: StabilizationPlan
    let timelineFPS: Int
    let sourceTimescale: Int32

    /// Core Image warp for the source frame shown at `frame`, in the buffer's pixel space.
    func ciTransform(clip: Clip, frame: Int, extent: CGRect) -> CGAffineTransform {
        let t = clip.sourceSeconds(atTimelineFrame: frame, fps: timelineFPS, sourceTimescale: sourceTimescale)
        return CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(plan.ciTransform(atSourceSeconds: t, width: extent.width, height: extent.height))
            .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }
}
