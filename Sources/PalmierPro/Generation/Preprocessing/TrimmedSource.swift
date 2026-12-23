import AVFoundation
import Foundation

struct TrimmedSource: Sendable {
    let sourceURL: URL
    let trimStartFrame: Int
    let trimEndFrame: Int
    let sourceFramesConsumed: Int
    let fps: FrameRate

    var hasTrim: Bool { trimStartFrame > 0 || trimEndFrame > 0 }
    var durationSeconds: Double { Double(sourceFramesConsumed) / fps.framesPerSecond }
    var timeRange: CMTimeRange {
        CMTimeRange(start: fps.time(forFrame: trimStartFrame), duration: fps.time(forFrame: sourceFramesConsumed))
    }
}
