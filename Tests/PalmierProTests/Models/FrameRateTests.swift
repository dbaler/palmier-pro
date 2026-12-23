import CoreMedia
import Foundation
import Testing
@testable import PalmierPro

@Suite("FrameRate")
struct FrameRateTests {

    private func decode(_ json: String) throws -> FrameRate {
        try JSONDecoder().decode(FrameRate.self, from: Data(json.utf8))
    }

    @Test(arguments: [
        ("30", FrameRate(nominal: 30)),
        ("25", FrameRate(nominal: 25)),
        ("29.97002997002997", FrameRate(nominal: 30, isNTSC: true)),
        ("29.97", FrameRate(nominal: 30, isNTSC: true)),
        ("23.976", FrameRate(nominal: 24, isNTSC: true)),
        ("59.94005994005994", FrameRate(nominal: 60, isNTSC: true)),
    ])
    func decodesWholeAndNTSCRates(json: String, expected: FrameRate) throws {
        #expect(try decode(json) == expected)
    }

    @Test(arguments: ["0", "-30", "27.5", "1e9"])
    func rejectsUnsupportedRates(json: String) {
        #expect(throws: DecodingError.self) { try decode(json) }
    }

    @Test(arguments: [FrameRate(nominal: 30), FrameRate(nominal: 30, isNTSC: true), FrameRate(nominal: 24, isNTSC: true)])
    func encodeRoundTrips(rate: FrameRate) throws {
        let data = try JSONEncoder().encode(rate)
        #expect(try JSONDecoder().decode(FrameRate.self, from: data) == rate)
    }

    @Test(arguments: [
        (29.98, FrameRate(nominal: 30, isNTSC: true)),
        (29.99, FrameRate(nominal: 30)),
        (59.96, FrameRate(nominal: 60, isNTSC: true)),
        (24.01, FrameRate(nominal: 24)),
        (30.0, FrameRate(nominal: 30)),
    ])
    func detectedPhoneRatesSnapToNearestSupportedRate(value: Double, expected: FrameRate) {
        #expect(FrameRate(detectedRate: value) == expected)
    }

    @Test(arguments: [27.5, 0, Double.nan])
    func detectedRateFarFromAnySupportedRateIsRejected(value: Double) {
        #expect(FrameRate(detectedRate: value) == nil)
    }

    @Test func savedProjectsStillRejectVariableRates() {
        #expect(FrameRate(framesPerSecond: 29.98) == nil)
    }

    @Test(arguments: [
        (FrameRate(nominal: 30, isNTSC: true), "29.97"),
        (FrameRate(nominal: 60, isNTSC: true), "59.94"),
        (FrameRate(nominal: 24, isNTSC: true), "23.976"),
        (FrameRate(nominal: 25), "25"),
    ])
    func descriptionUsesStandardRateLabels(rate: FrameRate, label: String) {
        #expect(rate.description == label)
    }

    @Test func wholeRateEncodesAsInteger() throws {
        #expect(String(decoding: try JSONEncoder().encode(FrameRate(nominal: 30)), as: UTF8.self) == "30")
    }

    @Test func ntscFrameDurationIsExact() {
        let rate = FrameRate(nominal: 30, isNTSC: true)
        #expect(rate.frameDuration == CMTime(value: 1001, timescale: 30000))
        #expect(rate.time(forFrame: 30000) == CMTime(value: 1001, timescale: 1))
    }

    @Test func longNTSCTimelineDoesNotDrift() {
        let rate = FrameRate(nominal: 30, isNTSC: true)
        let tenHours = 30 * 3600 * 10
        var summed = CMTime.zero
        for _ in 0..<tenHours { summed = summed + rate.frameDuration }
        #expect(summed == rate.time(forFrame: tenHours))
        #expect(rate.frame(at: summed) == tenHours)
    }

    @Test(arguments: [0, 1, 29, 30, 1_799, 107_892, 1_078_920])
    func frameTimeRoundTrips(frame: Int) {
        for rate in [FrameRate(nominal: 30), FrameRate(nominal: 30, isNTSC: true), FrameRate(nominal: 24, isNTSC: true)] {
            #expect(rate.frame(at: rate.time(forFrame: frame)) == frame)
        }
    }

    @Test func timelineDecodesOfficialNTSCProjectRate() throws {
        let original = Timeline()
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
        object["fps"] = 29.97002997002997
        let data = try JSONSerialization.data(withJSONObject: object)
        let timeline = try JSONDecoder().decode(Timeline.self, from: data)
        #expect(timeline.fps == FrameRate(nominal: 30, isNTSC: true))
    }

    @Test func ntscVideoCompositionUses1001FrameDuration() {
        let timeline = Fixtures.timeline(fps: FrameRate(nominal: 30, isNTSC: true))
        let (_, videoComposition) = CompositionBuilder.buildVisuals(
            timeline: timeline,
            trackMappings: [],
            compositionDuration: .zero,
            renderSize: CGSize(width: 320, height: 180)
        )
        #expect(videoComposition.frameDuration == CMTime(value: 1001, timescale: 30000))
    }
}
