import Foundation

/// Per-frame camera motion of one media file, measured once and reused by every clip of it.
struct StabilizationAnalysis: Codable, Sendable, Equatable {
    /// Bump when the measurement changes so cached results are recomputed.
    static let currentVersion = 2

    var version: Int = currentVersion
    /// Width ÷ height of the decoded (unrotated) frame.
    var aspect: Double
    /// The video track's natural time scale; the composition rounds trims to it.
    var sourceTimescale: Int32
    /// Presentation time of each frame, seconds, ascending.
    var frameTimes: [Double]
    /// Motion from the previous frame to this one; the first entry is identity.
    var motions: [Similarity]
    /// Fraction of flow vectors that agreed with the fitted motion.
    var confidences: [Float]

    var isWellFormed: Bool {
        version == Self.currentVersion && aspect.isFinite && aspect > 0 && sourceTimescale > 0
            && !frameTimes.isEmpty && frameTimes.count == motions.count && motions.count == confidences.count
    }

    /// Frames per second from the median frame interval.
    var nominalFrameRate: Double {
        guard frameTimes.count > 1 else { return 30 }
        var deltas = zip(frameTimes.dropFirst(), frameTimes).map { $0 - $1 }.filter { $0 > 0 }
        guard !deltas.isEmpty else { return 30 }
        deltas.sort()
        return 1 / deltas[deltas.count / 2]
    }
}
