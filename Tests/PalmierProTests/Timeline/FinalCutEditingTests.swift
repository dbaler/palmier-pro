import Foundation
import Testing
@testable import PalmierPro

@Suite("Final Cut editing")
@MainActor
struct FinalCutEditingTests {
    nonisolated static let rates: [FrameRate] = [30, FrameRate(nominal: 30, isNTSC: true)]

    private func editor(fps: FrameRate, _ tracks: [Track]) -> (EditorViewModel, UndoManager) {
        let e = EditorViewModel()
        let undo = UndoManager()
        e.undo.attach(undo)
        e.timeline = Fixtures.timeline(fps: fps, tracks: tracks)
        return (e, undo)
    }

    private func storyline(fps: FrameRate, connected: [Clip] = []) -> (EditorViewModel, UndoManager) {
        editor(fps: fps, [
            Fixtures.videoTrack(id: "V2", clips: connected),
            Fixtures.videoTrack(id: "V1", clips: [
                Fixtures.clip(id: "a", start: 0, duration: 30, trimEnd: 60),
                Fixtures.clip(id: "b", start: 30, duration: 30, trimStart: 30, trimEnd: 30),
                Fixtures.clip(id: "c", start: 60, duration: 30, trimStart: 30),
            ]),
        ])
    }

    private func asset(_ id: String = "new", seconds: Double = 1) -> MediaAsset {
        MediaAsset(id: id, url: URL(fileURLWithPath: "/tmp/\(id).png"), type: .image, name: id, duration: seconds)
    }

    private func track(_ e: EditorViewModel, _ id: String) -> Track {
        e.timeline.tracks.first { $0.id == id }!
    }

    private func starts(_ e: EditorViewModel, track: String) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: e.timeline.tracks.first { $0.id == track }!.clips.map { ($0.id, $0.startFrame) })
    }

    @Test func primaryStorylineIsTheBottomVisualTrack() {
        let (e, _) = storyline(fps: 30)
        #expect(e.timeline.primaryStorylineTrackIndex == 1)
    }

    @Test(arguments: rates)
    func appendAddsAfterTheLastPrimaryClip(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        let image = asset()
        e.mediaAssets = [image]
        e.selectedMediaAssetIds = [image.id]

        e.editIntoStoryline(.append)

        let added = track(e, "V1").clips.first { $0.mediaRef == image.id }
        #expect(added?.startFrame == 90)
    }

    @Test(arguments: rates)
    func insertSplitsAtThePlayheadAndPushesLaterClips(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        let image = asset()
        e.mediaAssets = [image]
        e.selectedMediaAssetIds = [image.id]
        e.currentFrame = 45
        let length = e.clipDurationFrames(for: image, segment: nil)

        e.editIntoStoryline(.insert)

        let clips = track(e, "V1").clips
        #expect(clips.first { $0.mediaRef == image.id }?.startFrame == 45)
        #expect(clips.first { $0.id == "c" }?.startFrame == 60 + length)
        #expect(clips.contains { $0.id != "b" && $0.startFrame == 45 + length && $0.mediaRef == "media-1" })
    }

    @Test(arguments: rates)
    func connectPlacesAboveThePrimaryStorylineWithoutMovingIt(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        let image = asset()
        e.mediaAssets = [image]
        e.selectedMediaAssetIds = [image.id]
        e.currentFrame = 10

        e.editIntoStoryline(.connect)

        #expect(e.timeline.tracks[0].clips.first?.startFrame == 10)
        #expect(starts(e, track: "V1") == ["a": 0, "b": 30, "c": 60])
    }

    @Test(arguments: rates)
    func overwriteReplacesWithoutRippling(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        let image = asset()
        e.mediaAssets = [image]
        e.selectedMediaAssetIds = [image.id]
        e.currentFrame = 30

        e.editIntoStoryline(.overwrite)

        let clips = track(e, "V1").clips
        #expect(clips.first { $0.mediaRef == image.id }?.startFrame == 30)
        #expect(clips.first { $0.id == "c" }?.startFrame ?? 60 >= 60)
        #expect(track(e, "V1").endFrame == 90)
    }

    @Test(arguments: rates)
    func sourceRangeLimitsTheEdit(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        let video = MediaAsset(id: "src", url: URL(fileURLWithPath: "/tmp/src.mov"), type: .video, name: "src", duration: 10)
        e.mediaAssets = [video]
        e.selectedMediaAssetIds = [video.id]
        e.sourceRange = SourceRangeSelection(assetId: "src", startFrame: 30, endFrame: 45)

        e.editIntoStoryline(.append)

        let added = track(e, "V1").clips.first { $0.mediaRef == "src" }
        #expect(added?.startFrame == 90)
        #expect(added?.durationFrames == 15)
    }

    @Test(arguments: rates)
    func trimEndRipplesThePrimaryStoryline(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.selectedClipIds = ["a"]
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(starts(e, track: "V1") == ["a": 0, "b": 20, "c": 50])
    }

    @Test(arguments: rates)
    func trimEndUsesTheClipUnderThePlayheadWhenTheSelectionIsElsewhere(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.selectedClipIds = ["c"]
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(starts(e, track: "V1") == ["a": 0, "b": 20, "c": 50])
        #expect(e.clipFor(id: "c")?.durationFrames == 30)
    }

    @Test(arguments: rates)
    func trimEndWithNothingSelectedTrimsTheTopmostClip(fps: FrameRate) {
        let (e, _) = storyline(fps: fps, connected: [Fixtures.clip(id: "t", start: 10, duration: 30)])
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(e.clipFor(id: "t")?.durationFrames == 10)
        #expect(starts(e, track: "V1") == ["a": 0, "b": 30, "c": 60])
    }

    @Test(arguments: rates)
    func trimEndPrefersTheSelectedClipUnderThePlayhead(fps: FrameRate) {
        let (e, _) = storyline(fps: fps, connected: [Fixtures.clip(id: "t", start: 10, duration: 30)])
        e.selectedClipIds = ["a"]
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(e.clipFor(id: "a")?.durationFrames == 20)
        #expect(e.clipFor(id: "t")?.durationFrames == 30)
    }

    @Test(arguments: rates)
    func trimStartMovesThePlayheadToTheNewStart(fps: FrameRate) {
        let (e, undo) = storyline(fps: fps)
        e.selectedClipIds = ["b"]
        e.currentFrame = 40

        e.trimStartToPlayhead()

        #expect(starts(e, track: "V1") == ["a": 0, "b": 30, "c": 50])
        #expect(e.currentFrame == 30)
        undo.undo()
        #expect(e.clipFor(id: "b")?.durationFrames == 30)
    }

    @Test func trimStartOnAConnectedClipLeavesThePlayheadAtTheNewStart() {
        let (e, _) = storyline(fps: 30, connected: [Fixtures.clip(id: "t", start: 10, duration: 30)])
        e.currentFrame = 20

        e.trimStartToPlayhead()

        #expect(e.clipFor(id: "t")?.startFrame == 20)
        #expect(e.currentFrame == 20)
    }

    @Test func mediaDragGhostsShowTheAssetName() {
        let (e, _) = storyline(fps: 30)
        let talk = MediaAsset(id: "F3A1-UUID", url: URL(fileURLWithPath: "/tmp/talk.mov"), type: .video, name: "Talk Take 2", duration: 1)
        e.mediaAssets = [talk]
        let view = TimelineView(editor: e)
        let geometry = TimelineGeometry(pixelsPerFrame: 1, trackHeights: e.timeline.tracks.map(\.displayHeight))

        let ghosts = view.externalDragGhosts(assets: [talk], segments: [:], target: .existingTrack(0), frame: 10, geometry: geometry)

        #expect(!ghosts.isEmpty)
        #expect(ghosts.allSatisfy { $0.name == "Talk Take 2" })
    }

    private func overlaps(_ e: EditorViewModel) -> Bool {
        e.timeline.tracks.contains { track in
            let s = track.clips.sorted { $0.startFrame < $1.startFrame }
            return zip(s, s.dropFirst()).contains { $0.endFrame > $1.startFrame }
        }
    }

    @Test(arguments: rates)
    func rippleTrimMovesConnectedClipsInsteadOfRefusing(fps: FrameRate) {
        let (e, undo) = storyline(fps: fps, connected: [
            Fixtures.clip(id: "t1", start: 0, duration: 40),
            Fixtures.clip(id: "t2", start: 40, duration: 20),
        ])
        let before = e.timeline
        e.selectedClipIds = ["a"]
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(e.clipFor(id: "a")?.durationFrames == 20)
        #expect(e.clipFor(id: "t1")?.startFrame == 0)
        #expect(e.clipFor(id: "t2")?.startFrame == 30)
        #expect(e.clipFor(id: "t2")?.durationFrames == 20)
        #expect(!overlaps(e))
        #expect(e.mediaPanelToast == nil)
        undo.undo()
        #expect(e.timeline == before)
    }

    @Test(arguments: rates)
    func leftTrimKeepsConnectedClipsOnTheirPictureAndClampsTrimmedOnes(fps: FrameRate) {
        let (e, _) = storyline(fps: fps, connected: [
            Fixtures.clip(id: "early", start: 32, duration: 4),
            Fixtures.clip(id: "late", start: 50, duration: 4),
        ])

        e.trimEdge(clipId: "b", edge: .left, delta: 10)

        #expect(e.clipFor(id: "b")?.startFrame == 30)
        #expect(e.clipFor(id: "b")?.durationFrames == 20)
        #expect(e.clipFor(id: "early")?.startFrame == 30)
        #expect(e.clipFor(id: "late")?.startFrame == 40)
        #expect(e.clipFor(id: "c")?.startFrame == 50)
    }

    @Test func rippleTrimLeavesTracksWithSyncLockOff() {
        let (e, _) = storyline(fps: 30, connected: [Fixtures.clip(id: "t", start: 70, duration: 10)])
        e.timeline.tracks[0].syncLocked = false

        e.trimEdge(clipId: "a", edge: .right, delta: -10)

        #expect(e.clipFor(id: "c")?.startFrame == 50)
        #expect(e.clipFor(id: "t")?.startFrame == 70)
    }

    @Test func rippleTrimRefusesASplitMulticamGroup() {
        var angle = Fixtures.clip(id: "angle", start: 60, duration: 30)
        angle.multicamGroupId = "mc"
        let (e, undo) = storyline(fps: 30, connected: [angle])
        e.timeline.tracks[0].syncLocked = false
        e.timeline.tracks[1].clips[2].multicamGroupId = "mc"

        e.trimEdge(clipId: "b", edge: .right, delta: -10)

        #expect(e.clipFor(id: "b")?.durationFrames == 30)
        #expect(e.mediaPanelToast != nil)
        #expect(!undo.canUndo)
    }

    @Test(arguments: rates)
    func positionToolTrimLeavesAGap(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.toolMode = .position
        e.selectedClipIds = ["a"]
        e.currentFrame = 20

        e.trimEndToPlayhead()

        #expect(starts(e, track: "V1") == ["a": 0, "b": 30, "c": 60])
        #expect(e.clipFor(id: "a")?.durationFrames == 20)
    }

    @Test(arguments: rates)
    func rollMovesTheEditPointAndKeepsTheLength(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)

        e.rollEdit(outgoingClipId: "a", incomingClipId: "b", delta: 5)

        #expect(e.clipFor(id: "a")?.durationFrames == 35)
        #expect(e.clipFor(id: "b")?.startFrame == 35)
        #expect(e.clipFor(id: "b")?.durationFrames == 25)
        #expect(track(e, "V1").endFrame == 90)
    }

    @Test func rollStopsAtSourceMedia() {
        let a = Fixtures.clip(id: "a", start: 0, duration: 30, trimEnd: 3)
        let b = Fixtures.clip(id: "b", start: 30, duration: 30, trimStart: 30)
        #expect(EditorViewModel.rollLimit(outgoing: a, incoming: b, delta: 10) == 3)
        #expect(EditorViewModel.rollLimit(outgoing: a, incoming: b, delta: -40) == -29)
    }

    @Test(arguments: rates)
    func nudgeWithBothEdgesRolls(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.selectedClipIds = ["b"]
        e.currentFrame = 31

        e.selectEdges(.selectBothEdges)
        e.nudge(by: -1)

        #expect(e.clipFor(id: "a")?.durationFrames == 29)
        #expect(e.clipFor(id: "b")?.startFrame == 29)
    }

    @Test(arguments: rates)
    func magneticMoveCarriesConnectedClips(fps: FrameRate) {
        let title = Fixtures.clip(id: "title", start: 5, duration: 10)
        let (e, _) = storyline(fps: fps, connected: [title])

        e.magneticMove(clipIds: ["a"], toFrame: 88)

        #expect(starts(e, track: "V1") == ["b": 0, "c": 30, "a": 60])
        #expect(e.clipFor(id: "title")?.startFrame == 65)
    }

    @Test(arguments: rates)
    func magneticMoveUndoesInOneStep(fps: FrameRate) {
        let (e, undo) = storyline(fps: fps)
        let before = e.timeline

        e.magneticMove(clipIds: ["c"], toFrame: 0)
        #expect(starts(e, track: "V1") == ["c": 0, "a": 30, "b": 60])

        undo.undo()
        #expect(e.timeline == before)
        undo.redo()
        #expect(starts(e, track: "V1") == ["c": 0, "a": 30, "b": 60])
    }

    @Test func magneticMoveRefusesNonAdjacentClips() {
        let (e, _) = storyline(fps: 30)
        #expect(throws: StorylineLayout.Refusal.notAdjacent) {
            try StorylineLayout.move(tracks: e.timeline.tracks, primaryIndex: 1, clipIds: ["a", "c"], toFrame: 90)
        }
    }

    @Test func magneticMoveLeavesAMusicBedSpanningTheEdit() {
        let (e, _) = storyline(fps: 30)
        e.timeline.tracks.append(Fixtures.audioTrack(clips: [Fixtures.clip(id: "music", mediaType: .audio, start: 20, duration: 20)]))

        e.magneticMove(clipIds: ["b"], toFrame: 90)

        #expect(starts(e, track: "V1") == ["a": 0, "c": 30, "b": 60])
        #expect(e.clipFor(id: "music")?.startFrame == 20)
        #expect(e.mediaPanelToast == nil)
    }

    @Test func connectedClipThatCollidesMovesToANewTrack() throws {
        let title = Fixtures.clip(id: "title", start: 0, duration: 10)
        let blocker = Fixtures.clip(id: "blocker", start: 60, duration: 30)
        let tracks = storyline(fps: 30, connected: [title, blocker]).0.timeline.tracks
        let edit = StorylineLayout.Edit(shifts: ["title": 60])

        let result = try StorylineLayout.apply(edit, to: tracks, primaryIndex: 1)

        #expect(result.count == 3)
        #expect(result[2].clips.map(\.id) == ["a", "b", "c"])
        let titleTrack = try #require(result.firstIndex { $0.clips.contains { $0.id == "title" } })
        #expect(result[titleTrack].clips.map(\.id) == ["title"])
        #expect(result.flatMap(\.clips).first { $0.id == "blocker" }?.startFrame == 60)
    }

    @Test(arguments: rates)
    func deleteKeepsConnectedClipsOverLaterClipsInSync(fps: FrameRate) {
        let (e, _) = storyline(fps: fps, connected: [Fixtures.clip(id: "title", start: 65, duration: 10)])
        e.selectedClipIds = ["b"]

        e.deleteSelectionClosingGaps()

        #expect(e.clipFor(id: "c")?.startFrame == 30)
        #expect(e.clipFor(id: "title")?.startFrame == 35)
    }

    @Test func refusedDeleteRemovesNothing() {
        var angle = Fixtures.clip(id: "angle", start: 30, duration: 30)
        angle.multicamGroupId = "mc"
        let (e, undo) = storyline(fps: 30, connected: [Fixtures.clip(id: "lifted", start: 70, duration: 5)])
        e.timeline.tracks.append(Fixtures.audioTrack(clips: [angle]))
        e.timeline.tracks[0].syncLocked = false
        e.timeline.tracks[1].clips[1].multicamGroupId = "mc"
        e.timeline.tracks[2].syncLocked = false
        let before = e.timeline
        e.selectedClipIds = ["lifted", "b"]

        e.deleteSelectionClosingGaps()

        #expect(e.timeline == before)
        #expect(!undo.canUndo)
    }

    @Test func nudgeOffThePrimaryMovesACollisionToAFreeTrack() {
        let (e, _) = storyline(fps: 30, connected: [
            Fixtures.clip(id: "t1", start: 0, duration: 10),
            Fixtures.clip(id: "t2", start: 10, duration: 10),
        ])
        e.selectedClipIds = ["t1"]

        e.nudge(by: 5)

        #expect(e.clipFor(id: "t1")?.startFrame == 5)
        #expect(e.clipFor(id: "t1")?.durationFrames == 10)
        #expect(e.clipFor(id: "t2")?.durationFrames == 10)
        #expect(!overlaps(e))
    }

    @Test(arguments: rates)
    func nudgeOnThePrimarySlidesBetweenNeighbours(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.selectedClipIds = ["b"]

        e.nudge(by: 5)

        #expect(e.clipFor(id: "a")?.durationFrames == 35)
        #expect(e.clipFor(id: "b")?.startFrame == 35)
        #expect(e.clipFor(id: "c")?.startFrame == 65)
        #expect(e.clipFor(id: "c")?.durationFrames == 25)
        #expect(track(e, "V1").endFrame == 90)
    }

    @Test func rollUsesTheTightestLimitOfLinkedPartners() {
        let (e, _) = storyline(fps: 30)
        e.timeline.tracks[1].clips[0].linkGroupId = "la"
        e.timeline.tracks.append(Fixtures.audioTrack(clips: [
            { var c = Fixtures.clip(id: "aa", mediaType: .audio, start: 0, duration: 30, trimEnd: 2); c.linkGroupId = "la"; return c }(),
        ]))

        e.rollEdit(outgoingClipId: "a", incomingClipId: "b", delta: 10)

        #expect(e.clipFor(id: "a")?.durationFrames == 32)
        #expect(e.clipFor(id: "aa")?.durationFrames == 32)
    }

    @Test(arguments: rates)
    func selectToolDropOnThePrimaryInsertsAtTheNearestEdit(fps: FrameRate) throws {
        let (e, undo) = storyline(fps: fps)
        let image = asset()
        e.mediaAssets = [image]
        let frame = try #require(e.storylineDropFrame(cursor: .existingTrack(1), atFrame: 34))

        e.placeDroppedAssets([image], cursor: .existingTrack(1), atFrame: frame, ripple: true)

        let added = try #require(track(e, "V1").clips.first { $0.mediaRef == image.id })
        #expect(added.startFrame == 30)
        #expect(e.clipFor(id: "b")?.startFrame == 30 + added.durationFrames)
        #expect(!overlaps(e))
        undo.undo()
        #expect(track(e, "V1").clips.count == 3)
    }

    @Test func positionToolDropOverwrites() {
        let (e, _) = storyline(fps: 30)
        e.toolMode = .position
        #expect(e.storylineDropFrame(cursor: .existingTrack(1), atFrame: 34) == nil)
    }

    @Test func draggingAConnectedClipIntoThePrimaryInserts() {
        let (e, _) = storyline(fps: 30, connected: [Fixtures.clip(id: "title", start: 5, duration: 10)])

        e.storylineMove([(clipId: "title", toTrack: 1, toFrame: 32)])

        #expect(starts(e, track: "V1") == ["a": 0, "title": 30, "b": 40, "c": 70])
    }

    @Test func draggingAPrimaryClipOffClosesTheHole() {
        let (e, _) = storyline(fps: 30)

        e.storylineMove([(clipId: "b", toTrack: 0, toFrame: 30)])

        #expect(starts(e, track: "V1") == ["a": 0, "c": 30])
        #expect(starts(e, track: "V2") == ["b": 30])
    }

    @Test func trimToolDragOnABothEdgeSelectionRolls() throws {
        let (e, _) = storyline(fps: 30)
        e.toolMode = .trim
        e.selectedClipIds = ["b"]
        e.currentFrame = 31
        e.selectEdges(.selectBothEdges)

        let pair = try #require(e.rollDragPair(clipId: "b", edge: .left))
        #expect(pair.outgoing == "a" && pair.incoming == "b")
        #expect(e.rollDragPair(clipId: "b", edge: .right) == nil)
        e.toolMode = .select
        #expect(e.rollDragPair(clipId: "b", edge: .left) == nil)
    }

    @Test func rollPreviewMatchesTheCommit() throws {
        let (e, _) = storyline(fps: 30)
        let preview = try #require(e.rollPreview(outgoingClipId: "a", incomingClipId: "b", delta: 5))

        e.rollEdit(outgoingClipId: "a", incomingClipId: "b", delta: 5)

        for resize in preview.resizes { #expect(e.clipFor(id: resize.clipId)?.durationFrames == resize.duration) }
        for shift in preview.shifts { #expect(e.clipFor(id: shift.clipId)?.startFrame == shift.newStartFrame) }
        #expect(preview.shifts.map(\.clipId) == ["b"])
    }

    @Test func shuttleResetsWheneverPlaybackStops() {
        let (e, _) = storyline(fps: 30)
        e.isPlaying = true
        e.shuttleStep = 4

        e.isPlaying = false

        #expect(e.shuttleStep == 0)
    }

    @Test func clipSelectionClearsSelectedEdges() {
        let (e, _) = storyline(fps: 30)
        e.selectedClipIds = ["b"]
        e.currentFrame = 31
        e.selectEdges(.selectBothEdges)
        #expect(e.selectedEdges != nil)

        e.selectedClipIds = ["c"]

        #expect(e.selectedEdges == nil)
    }

    @Test func undoClearsSelectedEdges() {
        let (e, undo) = storyline(fps: 30)
        e.trimEdge(clipId: "a", edge: .right, delta: -5)
        e.selectedClipIds = ["b"]
        e.currentFrame = 26
        e.selectEdges(.selectBothEdges)

        undo.undo()

        #expect(e.selectedEdges == nil)
    }

    @Test(arguments: rates)
    func deleteClosesTheGapAndShiftDeleteLeavesIt(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.selectedClipIds = ["b"]
        e.replaceSelectionWithGap()
        #expect(starts(e, track: "V1") == ["a": 0, "c": 60])

        let (f, _) = storyline(fps: fps)
        f.selectedClipIds = ["b"]
        f.deleteSelectionClosingGaps()
        #expect(starts(f, track: "V1") == ["a": 0, "c": 30])
    }

    @Test(arguments: rates)
    func bladeWithoutSelectionCutsThePrimaryClip(fps: FrameRate) {
        let (e, _) = storyline(fps: fps)
        e.currentFrame = 40
        e.bladeAtPlayhead()
        #expect(track(e, "V1").clips.count == 4)
    }

    @Test func disableToggleIsAbsentFromTheFileWhenEnabled() throws {
        let (e, _) = storyline(fps: 30)
        e.selectedClipIds = ["a"]
        e.toggleSelectedClipsEnabled()
        #expect(e.clipFor(id: "a")?.isEnabled == false)
        #expect(e.timeline.withoutDisabledClips.tracks[1].clips.map(\.id) == ["b", "c"])

        e.toggleSelectedClipsEnabled()
        let json = String(decoding: try JSONEncoder().encode(e.clipFor(id: "a")!), as: UTF8.self)
        #expect(!json.contains("disabled"))
    }

    @Test func disabledClipRoundTripsThroughTheProjectFile() throws {
        var clip = Fixtures.clip(id: "a", start: 0, duration: 30)
        clip.disabled = true
        let decoded = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(clip))
        #expect(decoded.disabled == true)
    }

    @Test(arguments: ["01:00", "00:00:01:00", "30"])
    func durationEntryParsesTimecodeAndFrames(text: String) {
        #expect(DurationEntry.frames(from: text, fps: 30) == 30)
    }

    @Test(arguments: ["", "abc", "-5", "1:2:3:4:5", "0"])
    func durationEntryRejectsInvalidText(text: String) {
        #expect(DurationEntry.frames(from: text, fps: 30) == nil)
    }

    private func storylineOverMusic(fps: FrameRate = 30, primaryAudio: Bool = false) -> (EditorViewModel, UndoManager) {
        var b = Fixtures.clip(id: "b", start: 30, duration: 30, trimStart: 30, trimEnd: 30)
        var tracks = [
            Fixtures.videoTrack(id: "V2"),
            Fixtures.videoTrack(id: "V1", clips: [
                Fixtures.clip(id: "a", start: 0, duration: 30, trimEnd: 60),
                b,
                Fixtures.clip(id: "c", start: 60, duration: 30, trimStart: 30),
            ]),
            Fixtures.audioTrack(id: "A1", clips: [Fixtures.clip(id: "bed", mediaType: .audio, start: 0, duration: 300, trimStart: 12)]),
        ]
        if primaryAudio {
            b.linkGroupId = "lb"
            var ba = Fixtures.clip(id: "ba", mediaType: .audio, start: 30, duration: 30, trimStart: 30, trimEnd: 30)
            ba.linkGroupId = "lb"
            tracks[1].clips[1] = b
            tracks.insert(Fixtures.audioTrack(id: "A0", clips: [ba]), at: 2)
        }
        return editor(fps: fps, tracks)
    }

    private func soundAsset() -> MediaAsset {
        MediaAsset(id: "talk", url: URL(fileURLWithPath: "/tmp/talk.mov"), type: .video, name: "talk", duration: 1)
    }

    nonisolated static let storylineEdits: [EditorViewModel.StorylineEdit] = [.append, .insert, .connect, .overwrite]

    @Test(arguments: storylineEdits)
    func addingAClipWithSoundLeavesTheMusicBedWhole(edit: EditorViewModel.StorylineEdit) throws {
        let (e, undo) = storylineOverMusic()
        let talk = soundAsset()
        e.mediaAssets = [talk]
        e.selectedMediaAssetIds = [talk.id]
        e.currentFrame = 45
        let before = try #require(e.clipFor(id: "bed"))

        e.editIntoStoryline(edit)

        #expect(e.clipFor(id: "bed") == before)
        #expect(e.timeline.tracks.flatMap(\.clips).contains { $0.mediaRef == talk.id && $0.mediaType == .audio })
        #expect(!overlaps(e))
        undo.undo()
        #expect(e.clipFor(id: "bed") == before)
        #expect(!e.timeline.tracks.flatMap(\.clips).contains { $0.mediaRef == talk.id })
    }

    @Test(arguments: [ToolMode.select, .position])
    func droppingOnThePrimaryLeavesTheMusicBedWhole(tool: ToolMode) throws {
        let (e, _) = storylineOverMusic()
        e.toolMode = tool
        let talk = soundAsset()
        e.mediaAssets = [talk]
        let before = try #require(e.clipFor(id: "bed"))
        let insertFrame = e.storylineDropFrame(cursor: .existingTrack(1), atFrame: 45)

        e.placeDroppedAssets([talk], cursor: .existingTrack(1), atFrame: insertFrame ?? 45, ripple: insertFrame != nil)

        #expect(e.clipFor(id: "bed") == before)
        #expect(!overlaps(e))
    }

    @Test func overwriteTakesTheReplacedClipsOwnSoundOnly() throws {
        let (e, _) = storylineOverMusic(primaryAudio: true)
        let talk = soundAsset()
        e.mediaAssets = [talk]
        e.selectedMediaAssetIds = [talk.id]
        e.currentFrame = 30
        let bed = try #require(e.clipFor(id: "bed"))
        let length = e.clipDurationFrames(for: talk, segment: nil)

        e.editIntoStoryline(.overwrite)

        #expect(e.clipFor(id: "bed") == bed)
        #expect(e.clipFor(id: "b") == nil || e.clipFor(id: "b")!.startFrame >= 30 + length)
        #expect(e.clipFor(id: "ba") == nil || e.clipFor(id: "ba")!.startFrame >= 30 + length)
        #expect(!overlaps(e))
    }

    @Test func selectToolAudioDropOnAnAudioTrackGoesToAFreeTrack() throws {
        let (e, _) = storylineOverMusic()
        let song = MediaAsset(id: "song", url: URL(fileURLWithPath: "/tmp/song.m4a"), type: .audio, name: "song", duration: 1)
        e.mediaAssets = [song]
        let bed = try #require(e.clipFor(id: "bed"))

        e.placeDroppedAssets([song], cursor: .existingTrack(2), atFrame: 40, ripple: false)

        #expect(e.clipFor(id: "bed") == bed)
        #expect(e.timeline.tracks.contains { $0.id != "A1" && $0.clips.contains { $0.mediaRef == "song" } })
    }

    @Test func positionToolAudioDropOnAnAudioTrackOverwrites() {
        let (e, _) = storylineOverMusic()
        e.toolMode = .position
        let song = MediaAsset(id: "song", url: URL(fileURLWithPath: "/tmp/song.m4a"), type: .audio, name: "song", duration: 1)
        e.mediaAssets = [song]

        e.placeDroppedAssets([song], cursor: .existingTrack(2), atFrame: 40, ripple: false)

        #expect(track(e, "A1").clips.contains { $0.mediaRef == "song" && $0.startFrame == 40 })
        #expect(e.clipFor(id: "bed")?.durationFrames == 40)
    }

    @Test func refusedInsertLeavesNoCut() {
        var angle = Fixtures.clip(id: "angle", start: 60, duration: 30)
        angle.multicamGroupId = "mc"
        let (e, undo) = storyline(fps: 30, connected: [angle])
        e.timeline.tracks[0].syncLocked = false
        e.timeline.tracks[1].clips[2].multicamGroupId = "mc"
        let image = asset()
        e.mediaAssets = [image]
        e.selectedMediaAssetIds = [image.id]
        e.currentFrame = 45

        e.editIntoStoryline(.insert)

        #expect(track(e, "V1").clips.map(\.id) == ["a", "b", "c"])
        #expect(e.clipFor(id: "b")?.durationFrames == 30)
        #expect(!undo.canUndo)
    }
}
