import Foundation

/// Robust similarity fit to point correspondences: RANSAC on 2-point samples, then a weighted
/// least-squares refit on the inliers. Moving subjects fall out as outliers.
enum CameraMotionFitter {
    struct Correspondence: Sendable {
        var x0: Double, y0: Double
        var x1: Double, y1: Double
    }

    struct Fit: Sendable, Equatable {
        var motion: Similarity
        /// Inlier fraction, 0…1.
        var confidence: Double
    }

    /// `threshold` is the inlier residual in frame-height units.
    static func fit(_ points: [Correspondence], threshold: Double = 0.004, iterations: Int = 96) -> Fit? {
        guard points.count >= 3 else { return nil }
        var rng = SplitMix64(seed: UInt64(truncatingIfNeeded: points.count) &* 0x9E37_79B9_7F4A_7C15)
        var best: (motion: Similarity, inliers: Int)?
        let t2 = threshold * threshold
        for _ in 0..<iterations {
            let i = Int(rng.next() % UInt64(points.count))
            let j = Int(rng.next() % UInt64(points.count))
            guard i != j, let m = twoPointSimilarity(points[i], points[j]), plausible(m) else { continue }
            let inliers = points.reduce(0) { $0 + (residual2(m, $1) < t2 ? 1 : 0) }
            if inliers > (best?.inliers ?? 0) { best = (m, inliers) }
        }
        guard var current = best?.motion else { return nil }
        // Refit twice so the inlier set settles on the dominant (background) motion.
        var inlierCount = 0
        for _ in 0..<2 {
            let inliers = points.filter { residual2(current, $0) < t2 * 2.25 }
            inlierCount = inliers.count
            guard inliers.count >= 3, let refit = leastSquares(inliers), plausible(refit) else { break }
            current = refit
        }
        inlierCount = points.reduce(0) { $0 + (residual2(current, $1) < t2 * 2.25 ? 1 : 0) }
        return Fit(motion: current, confidence: Double(inlierCount) / Double(points.count))
    }

    static func leastSquares(_ points: [Correspondence]) -> Similarity? {
        guard !points.isEmpty else { return nil }
        let n = Double(points.count)
        var mx0 = 0.0, my0 = 0.0, mx1 = 0.0, my1 = 0.0
        for p in points { mx0 += p.x0; my0 += p.y0; mx1 += p.x1; my1 += p.y1 }
        mx0 /= n; my0 /= n; mx1 /= n; my1 /= n
        var numR = 0.0, numI = 0.0, den = 0.0
        for p in points {
            let ax = p.x0 - mx0, ay = p.y0 - my0
            let bx = p.x1 - mx1, by = p.y1 - my1
            // (b)·conj(a)
            numR += bx * ax + by * ay
            numI += by * ax - bx * ay
            den += ax * ax + ay * ay
        }
        guard den > 1e-12 else { return Similarity(ar: 1, ai: 0, tx: mx1 - mx0, ty: my1 - my0) }
        let ar = numR / den, ai = numI / den
        let m = Similarity(ar: ar, ai: ai, tx: 0, ty: 0)
        let (rx, ry) = m.apply(x: mx0, y: my0)
        let result = Similarity(ar: ar, ai: ai, tx: mx1 - rx, ty: my1 - ry)
        return result.isFinite ? result : nil
    }

    private static func twoPointSimilarity(_ p: Correspondence, _ q: Correspondence) -> Similarity? {
        let dx0 = p.x0 - q.x0, dy0 = p.y0 - q.y0
        let dx1 = p.x1 - q.x1, dy1 = p.y1 - q.y1
        let den = dx0 * dx0 + dy0 * dy0
        guard den > 1e-6 else { return nil }
        let ar = (dx1 * dx0 + dy1 * dy0) / den
        let ai = (dy1 * dx0 - dx1 * dy0) / den
        let m = Similarity(ar: ar, ai: ai, tx: 0, ty: 0)
        let (rx, ry) = m.apply(x: p.x0, y: p.y0)
        return Similarity(ar: ar, ai: ai, tx: p.x1 - rx, ty: p.y1 - ry)
    }

    /// Rejects fits no handheld camera produces between adjacent frames.
    private static func plausible(_ m: Similarity) -> Bool {
        m.isFinite && abs(log(m.scale)) < 0.15 && abs(m.angle) < 0.35 && abs(m.tx) < 0.5 && abs(m.ty) < 0.5
    }

    private static func residual2(_ m: Similarity, _ p: Correspondence) -> Double {
        let (x, y) = m.apply(x: p.x0, y: p.y0)
        let dx = x - p.x1, dy = y - p.y1
        return dx * dx + dy * dy
    }
}

/// Deterministic PRNG so analysis results are reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
