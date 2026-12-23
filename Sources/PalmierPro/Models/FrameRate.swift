import CoreMedia

/// Exact timeline frame rate: whole rates (30) or NTSC rates (30000/1001).
struct FrameRate: Hashable, Sendable, CustomStringConvertible {
    /// Whole rate used for timecode fields; 30 for 29.97.
    let nominal: Int
    let isNTSC: Bool

    init(nominal: Int, isNTSC: Bool = false) {
        self.nominal = max(1, nominal)
        self.isNTSC = isNTSC
    }

    static let ntscNominals = [24, 30, 48, 60, 120]

    static let menuRates: [FrameRate] = [
        FrameRate(nominal: 24, isNTSC: true), 24, 25, FrameRate(nominal: 30, isNTSC: true), 30, 50,
        FrameRate(nominal: 60, isNTSC: true), 60,
    ]

    /// Snaps a decimal rate such as 29.97 to its exact rate; nil when it is neither whole nor NTSC.
    init?(framesPerSecond value: Double) {
        guard value.isFinite, value >= 1, value <= 1_000 else { return nil }
        if abs(value - value.rounded()) < 0.0005 {
            self.init(nominal: Int(value.rounded()))
            return
        }
        guard let nominal = Self.ntscNominals.first(where: { abs(Double($0) * 1000 / 1001 - value) < 0.005 }) else {
            return nil
        }
        self.init(nominal: nominal, isNTSC: true)
    }

    /// Nearest supported rate for a measured media rate; variable-rate phone clips report values like 29.98.
    init?(detectedRate value: Double) {
        guard value.isFinite, value >= 1, value <= 1_000 else { return nil }
        if let exact = FrameRate(framesPerSecond: value) {
            self = exact
            return
        }
        let whole = FrameRate(nominal: Int(value.rounded()))
        let candidates = [whole] + Self.ntscNominals.map { FrameRate(nominal: $0, isNTSC: true) }
        guard let nearest = candidates.min(by: { abs($0.framesPerSecond - value) < abs($1.framesPerSecond - value) }),
              abs(nearest.framesPerSecond - value) <= value * 0.01
        else { return nil }
        self = nearest
    }

    var frameDuration: CMTime {
        isNTSC ? CMTime(value: 1001, timescale: CMTimeScale(nominal * 1000)) : CMTime(value: 1, timescale: CMTimeScale(nominal))
    }

    var framesPerSecond: Double {
        isNTSC ? Double(nominal) * 1000 / 1001 : Double(nominal)
    }

    var secondsPerFrame: Double { 1 / framesPerSecond }

    func time(forFrame frame: Int) -> CMTime {
        isNTSC
            ? CMTime(value: CMTimeValue(frame) * 1001, timescale: CMTimeScale(nominal * 1000))
            : CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(nominal))
    }

    func seconds(forFrames frames: Int) -> Double {
        isNTSC ? Double(frames) * 1001 / Double(nominal * 1000) : Double(frames) / Double(nominal)
    }

    func seconds(forFrames frames: Double) -> Double { frames / framesPerSecond }

    /// Frame position for `seconds`, unrounded.
    func frames(forSeconds seconds: Double) -> Double { seconds * framesPerSecond }

    func frame(at time: CMTime) -> Int {
        guard time.isNumeric else { return 0 }
        let scaled = CMTimeConvertScale(time, timescale: CMTimeScale(isNTSC ? nominal * 1000 : nominal), method: .roundHalfAwayFromZero)
        return Int(isNTSC ? (Double(scaled.value) / 1001).rounded() : Double(scaled.value))
    }

    /// Number for JSON and tool payloads: Int 30, or Double 29.97.
    var jsonValue: Any { isNTSC ? (framesPerSecond * 1000).rounded() / 1000 : nominal }

    var description: String {
        guard isNTSC else { return "\(nominal)" }
        return nominal == 24 ? "23.976" : String(format: "%.2f", framesPerSecond)
    }
}

extension FrameRate: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let value = try c.decode(Double.self)
        guard let rate = FrameRate(framesPerSecond: value) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported frame rate \(value)")
        }
        self = rate
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if isNTSC { try c.encode(framesPerSecond) } else { try c.encode(nominal) }
    }
}

extension FrameRate: ExpressibleByIntegerLiteral {
    init(integerLiteral value: Int) { self.init(nominal: value) }
}
