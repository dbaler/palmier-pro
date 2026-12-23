import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox
import Vision

/// Measures per-frame camera motion with Vision's neural optical flow on downscaled frames.
/// People are masked out so a selfie subject moving with the camera doesn't read as a still background.
enum StabilizationAnalyzer {
    enum AnalysisError: Error, Equatable {
        case noVideoTrack
        case unreadable(String)
        case tooShort
    }

    static let analysisHeight = 360
    static let gridColumns = 32
    static let gridRows = 18

    /// Fewest background grid points needed before people are excluded from the fit.
    static let minimumBackgroundPoints = 48

    @concurrent
    static func analyze(
        url: URL,
        excludingPeople: Bool = true,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> StabilizationAnalysis {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw AnalysisError.noVideoTrack }
        let (naturalSize, timeRange, nominalRate, timescale) = try await track.load(
            .naturalSize, .timeRange, .nominalFrameRate, .naturalTimeScale)
        guard naturalSize.width > 0, naturalSize.height > 0 else { throw AnalysisError.noVideoTrack }
        try Task.checkCancellation()

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw AnalysisError.unreadable(error.localizedDescription) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AnalysisError.unreadable("output") }
        reader.add(output)
        guard reader.startReading() else {
            throw AnalysisError.unreadable(reader.error?.localizedDescription ?? "startReading")
        }
        defer { if reader.status == .reading { reader.cancelReading() } }

        let aspect = Double(naturalSize.width / naturalSize.height)
        let width = evenWidth(aspect: aspect)
        let scaler = try FrameScaler(width: width, height: analysisHeight)
        let flowScale = try flowScale(width: width, height: analysisHeight)
        let expectedFrames = max(1, timeRange.duration.seconds * Double(nominalRate > 0 ? nominalRate : 30))

        var times: [Double] = []
        var motions: [Similarity] = []
        var confidences: [Float] = []
        var previous: CVPixelBuffer?
        var previousMask: PersonMask?
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time.isFinite else { continue }
            let scaled = try scaler.scale(image)
            let mask = excludingPeople ? autoreleasepool { PersonMask(frame: scaled) } : nil
            if let previous {
                let fit = autoreleasepool {
                    measureMotion(from: previous, to: scaled, flowScale: flowScale, excluding: previousMask)
                }
                motions.append(fit?.motion ?? .identity)
                confidences.append(Float(fit?.confidence ?? 0))
            } else {
                motions.append(.identity)
                confidences.append(1)
            }
            times.append(time)
            previous = scaled
            previousMask = mask
            if times.count % 30 == 0 { progress(min(1, Double(times.count) / expectedFrames)) }
        }
        try Task.checkCancellation()
        if reader.status == .failed { throw AnalysisError.unreadable(reader.error?.localizedDescription ?? "read") }
        guard times.count >= 2 else { throw AnalysisError.tooShort }
        progress(1)
        return StabilizationAnalysis(aspect: aspect, sourceTimescale: timescale, frameTimes: times,
                                     motions: motions, confidences: confidences)
    }

    /// Camera motion between two equally sized frames, in frame-height units.
    static func measureMotion(
        from previous: CVPixelBuffer, to current: CVPixelBuffer, flowScale: FlowScale, excluding mask: PersonMask? = nil
    ) -> CameraMotionFitter.Fit? {
        let points = backgroundPoints(flowCorrespondences(from: previous, to: current, flowScale: flowScale), excluding: mask)
        if let fit = CameraMotionFitter.fit(points), fit.confidence >= Double(StabilizationPathSolver.minimumConfidence) {
            return fit
        }
        return registrationFit(from: previous, to: current)
    }

    /// Vision reports flow in a resolution-dependent unit, so measure a known shift at the analysis size.
    /// Multipliers from Vision's flow units to pixels; they depend on resolution and differ per axis.
    struct FlowScale: Sendable {
        var x: Double
        var y: Double
        static let unit = FlowScale(x: 1, y: 1)
    }

    static func flowScale(width: Int, height: Int) throws -> FlowScale {
        let shift = (x: 8.0, y: 8.0)
        let a = try CalibrationTexture.make(width: width, height: height, dx: 0, dy: 0)
        let b = try CalibrationTexture.make(width: width, height: height, dx: Int(shift.x), dy: Int(shift.y))
        let points = flowCorrespondences(from: a, to: b, flowScale: .unit)
        guard let fit = CameraMotionFitter.fit(points) else { throw AnalysisError.unreadable("flow calibration") }
        let measured = (x: fit.motion.tx * Double(height), y: fit.motion.ty * Double(height))
        guard measured.x.isFinite, measured.y.isFinite,
              measured.x > shift.x * 0.05, measured.y > shift.y * 0.05 else {
            throw AnalysisError.unreadable("flow calibration")
        }
        return FlowScale(x: shift.x / measured.x, y: shift.y / measured.y)
    }

    static func flowCorrespondences(
        from previous: CVPixelBuffer, to current: CVPixelBuffer, flowScale: FlowScale
    ) -> [CameraMotionFitter.Correspondence] {
        // Flow is computed for the handler's image toward the targeted one: previous pixel + flow = current pixel.
        let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: current, options: [:])
        request.revision = VNGenerateOpticalFlowRequestRevision2
        request.computationAccuracy = .high
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        let handler = VNImageRequestHandler(cvPixelBuffer: previous, options: [:])
        guard (try? handler.perform([request])) != nil,
              let flow = request.results?.first?.pixelBuffer else { return [] }

        let width = Double(CVPixelBufferGetWidth(previous)), height = Double(CVPixelBufferGetHeight(previous))
        let fw = CVPixelBufferGetWidth(flow), fh = CVPixelBufferGetHeight(flow)
        guard fw > 0, fh > 0 else { return [] }
        CVPixelBufferLockBaseAddress(flow, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(flow, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(flow) else { return [] }
        let rowBytes = CVPixelBufferGetBytesPerRow(flow)
        let sx = width / Double(fw), sy = height / Double(fh)

        var points: [CameraMotionFitter.Correspondence] = []
        points.reserveCapacity(gridColumns * gridRows)
        for row in 0..<gridRows {
            for col in 0..<gridColumns {
                let fx = Int((Double(col) + 0.5) / Double(gridColumns) * Double(fw) * 0.9 + Double(fw) * 0.05)
                let fy = Int((Double(row) + 0.5) / Double(gridRows) * Double(fh) * 0.9 + Double(fh) * 0.05)
                let pixel = base.advanced(by: fy * rowBytes + fx * 2 * MemoryLayout<Float>.size)
                    .assumingMemoryBound(to: Float.self)
                let u = Double(pixel[0]) * sx * flowScale.x, v = Double(pixel[1]) * sy * flowScale.y
                guard u.isFinite, v.isFinite else { continue }
                let x = (Double(fx) + 0.5) * sx, y = (Double(fy) + 0.5) * sy
                points.append(.init(
                    x0: (x - width / 2) / height, y0: (y - height / 2) / height,
                    x1: (x + u - width / 2) / height, y1: (y + v - height / 2) / height
                ))
            }
        }
        return points
    }

    /// Drops points on people unless too little background would remain.
    static func backgroundPoints(
        _ points: [CameraMotionFitter.Correspondence], excluding mask: PersonMask?
    ) -> [CameraMotionFitter.Correspondence] {
        guard let mask else { return points }
        let background = points.filter { !mask.containsPerson(x: $0.x0, y: $0.y0) }
        return background.count >= minimumBackgroundPoints ? background : points
    }

    /// Whole-frame registration, used when flow has no dominant motion (low texture, heavy blur).
    private static func registrationFit(from previous: CVPixelBuffer, to current: CVPixelBuffer) -> CameraMotionFitter.Fit? {
        let request = VNHomographicImageRegistrationRequest(targetedCVPixelBuffer: current, options: [:])
        let handler = VNImageRequestHandler(cvPixelBuffer: previous, options: [:])
        guard (try? handler.perform([request])) != nil,
              let h = request.results?.first?.warpTransform else { return nil }
        let width = Double(CVPixelBufferGetWidth(previous)), height = Double(CVPixelBufferGetHeight(previous))
        var points: [CameraMotionFitter.Correspondence] = []
        for row in 0..<6 {
            for col in 0..<10 {
                let x = (Double(col) + 0.5) / 10 * width, y = (Double(row) + 0.5) / 6 * height
                // warpTransform maps target (current) pixels onto the reference (previous).
                let p = h * SIMD3<Float>(Float(x), Float(y), 1)
                guard p.z != 0 else { continue }
                let px = Double(p.x / p.z), py = Double(p.y / p.z)
                points.append(.init(
                    x0: (px - width / 2) / height, y0: (py - height / 2) / height,
                    x1: (x - width / 2) / height, y1: (y - height / 2) / height
                ))
            }
        }
        guard let motion = CameraMotionFitter.leastSquares(points) else { return nil }
        return .init(motion: motion, confidence: Double(StabilizationPathSolver.minimumConfidence))
    }

    private static func evenWidth(aspect: Double) -> Int {
        max(2, Int((aspect * Double(analysisHeight) / 2).rounded()) * 2)
    }
}

/// Where people are in a frame, from Vision person segmentation, sampled in frame-height units around the center.
struct PersonMask {
    private let values: [UInt8]
    private let width: Int
    private let height: Int
    private let aspect: Double

    init(values: [UInt8], width: Int, height: Int, aspect: Double) {
        self.values = values
        self.width = width
        self.height = height
        self.aspect = aspect
    }

    init?(frame: CVPixelBuffer) {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, options: [:])
        guard (try? handler.perform([request])) != nil, let mask = request.results?.first?.pixelBuffer else { return nil }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        guard w > 0, h > 0 else { return nil }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(mask)
        var values = [UInt8](repeating: 0, count: w * h)
        for row in 0..<h {
            for col in 0..<w { values[row * w + col] = base[row * rowBytes + col] }
        }
        let frameAspect = Double(CVPixelBufferGetWidth(frame)) / Double(max(1, CVPixelBufferGetHeight(frame)))
        self.init(values: values, width: w, height: h, aspect: frameAspect)
    }

    /// `x` and `y` are centered on the frame and measured in frame heights, as correspondences are.
    func containsPerson(x: Double, y: Double) -> Bool {
        let u = x / aspect + 0.5, v = y + 0.5
        guard u >= 0, u < 1, v >= 0, v < 1 else { return false }
        return values[Int(v * Double(height)) * width + Int(u * Double(width))] > 127
    }
}

/// Band-limited synthetic texture with a known shift.
enum CalibrationTexture {
    static func make(width: Int, height: Int, dx: Int, dy: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { throw StabilizationAnalyzer.AnalysisError.unreadable("calibration buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
            throw StabilizationAnalyzer.AnalysisError.unreadable("calibration buffer")
        }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let sx = Double(x - dx), sy = Double(y - dy)
                var v = 0.0
                for k in 0..<6 {
                    let f = 0.02 * pow(1.9, Double(k)), d = Double(k) * 1.7
                    v += sin(sx * f * cos(d) + sy * f * sin(d) + Double(k) * 2.1) / Double(k + 1)
                }
                let byte = UInt8(max(0, min(255, (0.5 + v * 0.25) * 255)))
                let p = base + y * rowBytes + x * 4
                p[0] = byte; p[1] = 255 - byte; p[2] = byte / 2; p[3] = 255
            }
        }
        return buffer
    }
}

/// Hardware downscale into reusable BGRA buffers.
private final class FrameScaler {
    private let session: VTPixelTransferSession
    private let pool: CVPixelBufferPool

    init(width: Int, height: Int) throws {
        var session: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session) == noErr, let session else {
            throw StabilizationAnalyzer.AnalysisError.unreadable("pixel transfer")
        }
        VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal)
        var pool: CVPixelBufferPool?
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess, let pool else {
            throw StabilizationAnalyzer.AnalysisError.unreadable("buffer pool")
        }
        self.session = session
        self.pool = pool
    }

    deinit { VTPixelTransferSessionInvalidate(session) }

    func scale(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out,
              VTPixelTransferSessionTransferImage(session, from: source, to: out) == noErr else {
            throw StabilizationAnalyzer.AnalysisError.unreadable("scale")
        }
        return out
    }
}
