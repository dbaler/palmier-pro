import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import PalmierPro

@Suite struct StabilizationAnalyzerTests {
    @Test(arguments: [(640, 360), (202, 360), (480, 360)])
    func calibratedFlowMeasuresContentShiftInFrameHeightUnits(width: Int, height: Int) throws {
        let scale = try StabilizationAnalyzer.flowScale(width: width, height: height)
        let a = try CalibrationTexture.make(width: width, height: height, dx: 0, dy: 0)
        let b = try CalibrationTexture.make(width: width, height: height, dx: 12, dy: -6)
        let fit = try #require(StabilizationAnalyzer.measureMotion(from: a, to: b, flowScale: scale))
        #expect(abs(fit.motion.tx * Double(height) - 12) < 0.5)
        #expect(abs(fit.motion.ty * Double(height) - -6) < 0.5)
        #expect(abs(fit.motion.angle) < 0.005)
    }

    /// A subject filling the middle of the frame stays put while the background moves with the camera.
    private func selfiePoints(shift: Double) -> [CameraMotionFitter.Correspondence] {
        var points: [CameraMotionFitter.Correspondence] = []
        for row in 0..<18 {
            for col in 0..<32 {
                let x = (Double(col) + 0.5) / 32 * (16.0 / 9) - 8.0 / 9, y = (Double(row) + 0.5) / 18 - 0.5
                let onSubject = abs(x) < 0.6
                points.append(.init(x0: x, y0: y, x1: x + (onSubject ? 0 : shift), y1: y))
            }
        }
        return points
    }

    private func centerMask(width: Int = 64, height: Int = 36) -> PersonMask {
        var values = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            for col in 0..<width where abs((Double(col) + 0.5) / Double(width) - 0.5) * (16.0 / 9) < 0.6 {
                values[row * width + col] = 255
            }
        }
        return PersonMask(values: values, width: width, height: height, aspect: 16.0 / 9)
    }

    @Test func maskedSubjectLeavesBackgroundMotion() throws {
        let points = selfiePoints(shift: 0.03)
        let unmasked = try #require(CameraMotionFitter.fit(points))
        let masked = try #require(CameraMotionFitter.fit(StabilizationAnalyzer.backgroundPoints(points, excluding: centerMask())))
        #expect(abs(unmasked.motion.tx) < 0.001)
        #expect(abs(masked.motion.tx - 0.03) < 0.001)
    }

    @Test func subjectFillingTheFrameKeepsEveryPoint() {
        let width = 64, height = 36
        let mask = PersonMask(values: [UInt8](repeating: 255, count: width * height), width: width, height: height, aspect: 16.0 / 9)
        let points = selfiePoints(shift: 0.03)
        #expect(StabilizationAnalyzer.backgroundPoints(points, excluding: mask).count == points.count)
    }
}
