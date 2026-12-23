import Foundation
import Testing
@testable import PalmierPro

@MainActor
@Suite("Project settings detection")
struct ProjectSettingsDetectionTests {

    private func phoneClip(fps: Double) -> MediaAsset {
        let asset = MediaAsset(url: URL(fileURLWithPath: "/tmp/phone.mov"), type: .video, name: "phone", duration: 5)
        asset.sourceFPS = fps
        asset.sourceWidth = 1080
        asset.sourceHeight = 1920
        return asset
    }

    @Test func firstVariableRatePhoneClipSetsNearestNTSCRate() {
        let editor = EditorViewModel()
        editor.timeline.fps = 25
        _ = editor.checkProjectSettings(for: [phoneClip(fps: 29.98)])
        #expect(editor.timeline.fps == FrameRate(nominal: 30, isNTSC: true))
    }

    @Test func variableRateClipOnConfiguredEmptyTimelineReportsMismatch() {
        let editor = EditorViewModel()
        editor.timeline.fps = 25
        editor.timeline.settingsConfigured = true
        guard case .mismatch(let fps, _, _) = editor.checkProjectSettings(for: [phoneClip(fps: 59.96)]) else {
            Issue.record("expected a mismatch")
            return
        }
        #expect(fps == FrameRate(nominal: 60, isNTSC: true))
    }
}
