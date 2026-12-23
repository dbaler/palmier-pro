import AVFoundation

enum SourceMediaTimebase {
    static func absoluteTime(relativeSeconds: Double, trackStart: CMTime) -> CMTime {
        trackStart + CMTime(seconds: relativeSeconds, preferredTimescale: 60_000)
    }

    static func absoluteTime(relativeFrame: Int, fps: FrameRate, trackStart: CMTime) -> CMTime {
        trackStart + fps.time(forFrame: relativeFrame)
    }

    static func relativeSeconds(absoluteTime: CMTime, trackStart: CMTime) -> Double {
        (absoluteTime - trackStart).seconds
    }

    static func relativeSeconds(relativeFrame: Int, fps: FrameRate) -> Double {
        fps.seconds(forFrames: relativeFrame)
    }

    static func relativeFrame(absoluteTime: CMTime, fps: FrameRate, trackStart: CMTime) -> Int {
        let seconds = relativeSeconds(absoluteTime: absoluteTime, trackStart: trackStart)
        guard seconds.isFinite else { return 0 }
        return secondsToFrame(seconds: max(0, seconds), fps: fps)
    }
}
