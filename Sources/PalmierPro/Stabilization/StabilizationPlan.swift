import CoreGraphics
import Foundation

/// Render-ready corrections for one clip: a source-frame warp per analyzed frame in the clip's range.
struct StabilizationPlan: Sendable, Equatable {
    let frameTimes: [Double]
    /// Source frame space → stabilized frame space, auto-zoom included.
    let warps: [Similarity]
    let zoom: Double

    /// Warp for the frame on screen at `t`: the last one presented at or before it, as the decoder shows.
    func warp(atSourceSeconds t: Double) -> Similarity {
        guard !frameTimes.isEmpty else { return .identity }
        let limit = t + Self.timeTolerance
        var lo = 0, hi = frameTimes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frameTimes[mid] <= limit { lo = mid + 1 } else { hi = mid }
        }
        return warps[max(0, lo - 1)]
    }

    /// Absorbs floating-point error only; source frames are tens of milliseconds apart.
    static let timeTolerance = 1e-6

    func ciTransform(atSourceSeconds t: Double, width: CGFloat, height: CGFloat) -> CGAffineTransform {
        warp(atSourceSeconds: t).ciTransform(width: width, height: height)
    }
}

/// Turns measured camera motion into a smooth (or locked) camera path and per-frame corrections.
enum StabilizationPathSolver {
    static func plan(
        analysis: StabilizationAnalysis,
        settings: Stabilization,
        sourceRange: ClosedRange<Double>
    ) -> StabilizationPlan? {
        guard analysis.isWellFormed, sourceRange.lowerBound.isFinite, sourceRange.upperBound.isFinite else { return nil }
        let times = analysis.frameTimes
        let frameInterval = 1 / analysis.nominalFrameRate
        guard let lo = times.firstIndex(where: { $0 >= sourceRange.lowerBound - frameInterval }),
              let hi = times.lastIndex(where: { $0 <= sourceRange.upperBound + frameInterval }),
              lo <= hi else { return nil }

        let raw = cameraPath(analysis.motions, confidences: analysis.confidences, through: hi)
        let range = lo...hi
        let sigmaFrames = sigmaSeconds(for: settings.smoothness) * analysis.nominalFrameRate
        let target: [Similarity.Parameters]
        switch settings.mode {
        case .smooth:
            target = gaussian(Array(raw[range]), sigma: sigmaFrames)
        case .locked:
            let n = Double(range.count)
            let mean = raw[range].reduce(Similarity.Parameters.zero, +)
            target = Array(repeating: (1 / n) * mean, count: range.count)
        }

        let maxZoom = 1 / (1 - min(max(settings.cropLimit, Stabilization.cropLimitRange.lowerBound),
                                   Stabilization.cropLimitRange.upperBound))
        let aspect = analysis.aspect
        let rawRange = Array(raw[range])

        func correction(_ k: Double, _ i: Int) -> Similarity {
            let path = rawRange[i] + k * (target[i] - rawRange[i])
            return Similarity(path).composed(after: Similarity(rawRange[i]).inverse)
        }

        // Pull frames that would need more than the crop limit back toward the raw path.
        var strengths = (0..<range.count).map { i -> Double in
            guard requiredZoom(correction(1, i), aspect: aspect) > maxZoom else { return 1 }
            var a = 0.0, b = 1.0
            for _ in 0..<12 {
                let m = (a + b) / 2
                if requiredZoom(correction(m, i), aspect: aspect) > maxZoom { b = m } else { a = m }
            }
            return a
        }
        if strengths.contains(where: { $0 < 1 }) {
            let radius = max(1, Int((sigmaFrames / 2).rounded()))
            strengths = gaussian(minimumFilter(strengths, radius: radius), sigma: Double(radius))
        }

        let corrections = (0..<range.count).map { correction(strengths[$0], $0) }
        let needed = corrections.map { requiredZoom($0, aspect: aspect) }.max() ?? 1
        let zoom = min(max(needed, 1), maxZoom)
        let zoomWarp = Similarity(ar: zoom, ai: 0, tx: 0, ty: 0)
        return StabilizationPlan(
            frameTimes: Array(times[range]),
            warps: corrections.map { zoomWarp.composed(after: $0) },
            zoom: zoom
        )
    }

    static func sigmaSeconds(for smoothness: Double) -> Double {
        let s = min(max(smoothness, 0), 1)
        return 0.15 + 2.85 * pow(s, 1.5)
    }

    /// Cumulative camera path in additive parameters; unreliable frames contribute no motion.
    static func cameraPath(_ motions: [Similarity], confidences: [Float], through last: Int) -> [Similarity.Parameters] {
        var path: [Similarity.Parameters] = []
        path.reserveCapacity(last + 1)
        var cumulative = Similarity.identity
        var angle = 0.0, logScale = 0.0
        for i in 0...last {
            let m = confidences[i] >= minimumConfidence && motions[i].isFinite ? motions[i] : .identity
            cumulative = m.composed(after: cumulative)
            angle += m.angle
            logScale += log(m.scale)
            path.append(.init(tx: cumulative.tx, ty: cumulative.ty, angle: angle, logScale: logScale))
        }
        return path
    }

    static let minimumConfidence: Float = 0.2

    /// Smallest zoom about the frame center that keeps `warp`'s output fully covered by source pixels.
    static func requiredZoom(_ warp: Similarity, aspect: Double) -> Double {
        let inv = warp.inverse
        let halfW = aspect / 2, halfH = 0.5
        var uMax = 1.0
        var uMin = 0.0
        for (cx, cy) in [(halfW, halfH), (-halfW, halfH), (halfW, -halfH), (-halfW, -halfH)] {
            // inverse(c·u) = A·u + B, with A the rotated corner and B the inverse translation.
            let ax = inv.ar * cx - inv.ai * cy, ay = inv.ai * cx + inv.ar * cy
            for (a, b, limit) in [(ax, inv.tx, halfW), (ay, inv.ty, halfH)] {
                if abs(a) < 1e-12 {
                    if abs(b) > limit { return .infinity }
                    continue
                }
                let r1 = (limit - b) / a, r2 = (-limit - b) / a
                uMax = min(uMax, max(r1, r2))
                uMin = max(uMin, min(r1, r2))
            }
        }
        guard uMax > 1e-6, uMax >= uMin else { return .infinity }
        return 1 / uMax
    }

    static func gaussian(_ values: [Similarity.Parameters], sigma: Double) -> [Similarity.Parameters] {
        let tx = gaussian(values.map(\.tx), sigma: sigma)
        let ty = gaussian(values.map(\.ty), sigma: sigma)
        let angle = gaussian(values.map(\.angle), sigma: sigma)
        let logScale = gaussian(values.map(\.logScale), sigma: sigma)
        return values.indices.map { .init(tx: tx[$0], ty: ty[$0], angle: angle[$0], logScale: logScale[$0]) }
    }

    /// Edge-normalized Gaussian approximation: three box passes, O(n) for any sigma.
    static func gaussian(_ values: [Double], sigma: Double) -> [Double] {
        guard values.count > 1, sigma > 0.01 else { return values }
        let radius = min(values.count - 1, max(1, Int(((4 * sigma * sigma + 1).squareRoot() - 1) / 2 + 0.5)))
        var out = values
        for _ in 0..<3 { out = boxBlur(out, radius: radius) }
        return out
    }

    /// Mean over the window clipped to the range.
    private static func boxBlur(_ values: [Double], radius: Int) -> [Double] {
        var prefix = [0.0]
        prefix.reserveCapacity(values.count + 1)
        for v in values { prefix.append(prefix[prefix.count - 1] + v) }
        return values.indices.map { i in
            let lo = max(0, i - radius), hi = min(values.count - 1, i + radius)
            return (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
        }
    }

    /// Sliding-window minimum with a monotonic queue, O(n).
    static func minimumFilter(_ values: [Double], radius: Int) -> [Double] {
        guard !values.isEmpty else { return values }
        var queue: [Int] = []
        var head = 0
        var out = [Double](repeating: 0, count: values.count)
        var next = 0
        for i in values.indices {
            while next < values.count, next <= i + radius {
                while queue.count > head, values[queue[queue.count - 1]] >= values[next] { queue.removeLast() }
                queue.append(next)
                next += 1
            }
            while queue[head] < i - radius { head += 1 }
            out[i] = values[queue[head]]
        }
        return out
    }
}
