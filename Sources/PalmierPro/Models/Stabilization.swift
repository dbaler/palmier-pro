import Foundation

/// Per-clip camera stabilization settings. Corrections come from the media's cached motion analysis.
struct Stabilization: Codable, Sendable, Equatable, Hashable {
    enum Mode: String, Codable, Sendable, CaseIterable {
        /// Follows the intended camera move and removes shake.
        case smooth
        /// Holds the framing still, like a tripod.
        case locked

        var displayName: String {
            switch self {
            case .smooth: L10n.key("Smooth")
            case .locked: L10n.key("Locked")
            }
        }
    }

    static let smoothnessRange = 0.0...1.0
    static let cropLimitRange = 0.0...0.4

    var mode: Mode = .smooth
    var smoothness: Double = 0.5
    /// Largest fraction of the frame the auto-zoom may crop away.
    var cropLimit: Double = 0.15

    init(mode: Mode = .smooth, smoothness: Double = 0.5, cropLimit: Double = 0.15) {
        self.mode = mode
        self.smoothness = smoothness
        self.cropLimit = cropLimit
    }

    private enum CodingKeys: String, CodingKey { case mode, smoothness, cropLimit }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Stabilization()
        func bounded(_ key: CodingKeys, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let v = try? c.decode(Double.self, forKey: key), v.isFinite else { return fallback }
            return min(max(v, range.lowerBound), range.upperBound)
        }
        self.init(
            mode: (try? c.decode(Mode.self, forKey: .mode)) ?? defaults.mode,
            smoothness: bounded(.smoothness, Self.smoothnessRange, defaults.smoothness),
            cropLimit: bounded(.cropLimit, Self.cropLimitRange, defaults.cropLimit)
        )
    }
}
