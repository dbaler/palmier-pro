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
}
