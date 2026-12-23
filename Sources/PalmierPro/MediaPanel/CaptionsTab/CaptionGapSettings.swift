struct CaptionGapSettings: Equatable, Sendable {
    static let maximumGapRange = 0.0...2.0
    static let `default` = CaptionGapSettings(uncheckedMaximumGapSeconds: 0.5)

    let maximumGapSeconds: Double

    init?(maximumGapSeconds: Double) {
        guard maximumGapSeconds.isFinite,
              Self.maximumGapRange.contains(maximumGapSeconds) else { return nil }
        self.init(uncheckedMaximumGapSeconds: maximumGapSeconds)
    }

    func maximumGapFrames(fps: FrameRate) -> Int {
        guard maximumGapSeconds > 0 else { return 0 }
        let frames = (maximumGapSeconds * fps.framesPerSecond).rounded(.down)
        guard frames.isFinite else { return 0 }
        return frames >= Double(Int.max) ? Int.max : Int(frames)
    }

    private init(uncheckedMaximumGapSeconds: Double) {
        self.maximumGapSeconds = uncheckedMaximumGapSeconds
    }
}
