import AppKit

/// Selected edit-point edges: the outgoing clip's right edge and/or the incoming clip's left edge.
struct EdgeSelection: Equatable {
    var outgoingClipId: String?
    var incomingClipId: String?

    var isRoll: Bool { outgoingClipId != nil && incomingClipId != nil }
}

/// Source range marked with I and O in a media tab, in timeline frames from the asset start.
struct SourceRangeSelection: Equatable {
    let assetId: String
    var startFrame: Int?
    var endFrame: Int?
}

/// Final Cut Pro editing commands. The primary storyline is the bottom visual track.
extension EditorViewModel {

    // MARK: - Targets

    var primaryStorylineTrackIndex: Int? { timeline.primaryStorylineTrackIndex }

    var isMagnetic: Bool { toolMode != .position }

    func isOnPrimaryStoryline(_ clipId: String) -> Bool {
        guard let primary = primaryStorylineTrackIndex, let loc = findClip(id: clipId) else { return false }
        return loc.trackIndex == primary
    }

    func primaryClip(at frame: Int) -> Clip? {
        guard let primary = primaryStorylineTrackIndex else { return nil }
        return timeline.tracks[primary].clips.first { $0.startFrame <= frame && frame < $0.endFrame }
    }

    /// Selected clips, else the primary storyline clip under the playhead.
    var editTargetClipIds: [String] {
        if !selectedClipIds.isEmpty {
            return timeline.tracks.flatMap(\.clips).map(\.id).filter { selectedClipIds.contains($0) }
        }
        return primaryClip(at: currentFrame).map { [$0.id] } ?? []
    }

    /// Edit targets without linked partners, so ripple edits act once per link group.
    private var leadEditTargetIds: [String] {
        var seen = Set<String>()
        var leads: [String] = []
        for id in editTargetClipIds where !seen.contains(id) {
            seen.formUnion(expandToLinkGroup([id]))
            leads.append(id)
        }
        return leads
    }

    // MARK: - Blade

    func bladeAtPlayhead() {
        let frame = currentFrame
        let points: [(trackIndex: Int, atFrame: Int)] = editTargetClipIds.compactMap { id in
            findClip(id: id).map { ($0.trackIndex, frame) }
        }
        guard !points.isEmpty else { return }
        splitClips(at: points)
    }

    func bladeAll() {
        let frame = currentFrame
        let points = timeline.tracks.indices.map { (trackIndex: $0, atFrame: frame) }
        splitClips(at: points)
    }

    // MARK: - Trim

    /// Trims an edge by `delta` timeline frames; primary storyline clips ripple while the tool is magnetic.
    func trimEdge(clipId: String, edge: TrimEdge, delta: Int) {
        guard delta != 0 else { return }
        if isMagnetic, isOnPrimaryStoryline(clipId) {
            if planRippleTrim(clipId: clipId, edge: edge, deltaFrames: delta, propagateToLinked: true)?.blockedAtFrame != nil {
                refuseWithToast(L10n.string("Clips on a sync-locked track have no room to ripple. Turn off sync lock on that track, or trim with the Position tool."))
                return
            }
            rippleTrimClip(clipId: clipId, edge: edge, deltaFrames: delta, propagateToLinked: true)
        } else {
            commitTrim(clipId: clipId, edge: edge, deltaFrames: delta, propagateToLinked: true)
        }
    }

    /// Edge drags ripple with the Trim tool and on the primary storyline with the Select tool; Shift ripples anywhere but Position.
    func ripplesEdgeDrag(clipId: String, shift: Bool) -> Bool {
        switch toolMode {
        case .trim: true
        case .select: shift || isOnPrimaryStoryline(clipId)
        case .position, .blade: false
        }
    }

    func trimStartToPlayhead() {
        let frame = currentFrame
        undo.perform("Trim Start") {
            for id in leadEditTargetIds {
                guard let clip = clipFor(id: id), clip.startFrame < frame, frame < clip.endFrame else { continue }
                trimEdge(clipId: id, edge: .left, delta: frame - clip.startFrame)
            }
        }
    }

    func trimEndToPlayhead() {
        let frame = currentFrame
        undo.perform("Trim End") {
            for id in leadEditTargetIds {
                guard let clip = clipFor(id: id), clip.startFrame < frame, frame < clip.endFrame else { continue }
                trimEdge(clipId: id, edge: .right, delta: frame - clip.endFrame)
            }
        }
    }

    func trimToRange() {
        guard let range = validSelectedTimelineRange else {
            refuseWithToast(L10n.string("Set a range with I and O first."))
            return
        }
        undo.perform("Trim to Selection") {
            for id in leadEditTargetIds {
                guard let clip = clipFor(id: id), clip.startFrame < range.endFrame, range.startFrame < clip.endFrame else { continue }
                if range.endFrame < clip.endFrame { trimEdge(clipId: id, edge: .right, delta: range.endFrame - clip.endFrame) }
                if let clip = clipFor(id: id), range.startFrame > clip.startFrame {
                    trimEdge(clipId: id, edge: .left, delta: range.startFrame - clip.startFrame)
                }
            }
        }
    }

    func changeDuration(clipId: String, to frames: Int) {
        guard frames > 0, let clip = clipFor(id: clipId) else { return }
        trimEdge(clipId: clipId, edge: .right, delta: frames - clip.durationFrames)
    }

    // MARK: - Edit edges

    func selectEdges(_ kind: EditorCommand) {
        guard let target = editTargetClipIds.first, let loc = findClip(id: target) else {
            selectedEdges = nil
            return
        }
        let track = timeline.tracks[loc.trackIndex]
        let clip = track.clips[loc.clipIndex]
        switch kind {
        case .selectLeftEdge:
            selectedEdges = EdgeSelection(outgoingClipId: nil, incomingClipId: clip.id)
        case .selectRightEdge:
            selectedEdges = EdgeSelection(outgoingClipId: clip.id, incomingClipId: nil)
        default:
            let editFrame = abs(currentFrame - clip.startFrame) <= abs(clip.endFrame - currentFrame) ? clip.startFrame : clip.endFrame
            let outgoing = track.clips.first { $0.endFrame == editFrame }
            let incoming = track.clips.first { $0.startFrame == editFrame }
            selectedEdges = EdgeSelection(outgoingClipId: outgoing?.id, incomingClipId: incoming?.id)
        }
        selectedClipIds = []
    }

    /// Nudges selected edges (trim or roll), else moves selected clips, by `frames`.
    func nudge(by frames: Int) {
        if let edges = selectedEdges {
            moveEdges(edges, by: frames)
        } else if !selectedClipIds.isEmpty {
            let moves: [(clipId: String, toTrack: Int, toFrame: Int)] = selectedClipIds.compactMap { id in
                findClip(id: id).map { (id, $0.trackIndex, timeline.tracks[$0.trackIndex].clips[$0.clipIndex].startFrame + frames) }
            }
            guard moves.allSatisfy({ $0.toFrame >= 0 }) else { return }
            moveClips(moves)
        }
    }

    func extendEditToPlayhead() {
        guard let edges = selectedEdges else {
            refuseWithToast(L10n.string("Select an edit edge with [ or ] first."))
            return
        }
        let editFrame: Int? = edges.incomingClipId.flatMap { clipFor(id: $0)?.startFrame }
            ?? edges.outgoingClipId.flatMap { clipFor(id: $0)?.endFrame }
        guard let editFrame else { return }
        moveEdges(edges, by: currentFrame - editFrame)
    }

    private func moveEdges(_ edges: EdgeSelection, by delta: Int) {
        guard delta != 0 else { return }
        if edges.isRoll, let outgoing = edges.outgoingClipId, let incoming = edges.incomingClipId {
            rollEdit(outgoingClipId: outgoing, incomingClipId: incoming, delta: delta)
        } else if let incoming = edges.incomingClipId {
            trimEdge(clipId: incoming, edge: .left, delta: delta)
        } else if let outgoing = edges.outgoingClipId {
            trimEdge(clipId: outgoing, edge: .right, delta: delta)
        }
    }

    /// Moves the edit point between two adjacent clips without changing the overall duration.
    func rollEdit(outgoingClipId: String, incomingClipId: String, delta: Int) {
        guard let outgoing = clipFor(id: outgoingClipId), let incoming = clipFor(id: incomingClipId),
              outgoing.endFrame == incoming.startFrame,
              let limit = Self.rollLimit(outgoing: outgoing, incoming: incoming, delta: delta),
              limit != 0 else { return }
        let pairs = rollPairs(outgoing: outgoing, incoming: incoming)
        var edits: [(clipId: String, trimStartFrame: Int, trimEndFrame: Int)] = []
        for clip in pairs.outgoing {
            let v = trimValues(for: clip, edge: .right, delta: limit)
            edits.append((clip.id, v.trimStart, v.trimEnd))
        }
        for clip in pairs.incoming {
            let v = trimValues(for: clip, edge: .left, delta: limit)
            edits.append((clip.id, v.trimStart, v.trimEnd))
        }
        undo.perform("Roll Edit") { trimClips(edits) }
    }

    /// Largest roll toward `delta` both clips allow, keeping one frame in each.
    nonisolated static func rollLimit(outgoing: Clip, incoming: Clip, delta: Int) -> Int? {
        func sourceRoom(_ frames: Int, _ clip: Clip) -> Int {
            clip.mediaType == .image || clip.mediaType == .text ? Int.max : Int((Double(frames) / max(clip.speed, 0.001)).rounded(.down))
        }
        if delta > 0 {
            return min(delta, sourceRoom(outgoing.trimEndFrame, outgoing), incoming.durationFrames - 1)
        }
        return max(delta, -sourceRoom(incoming.trimStartFrame, incoming), -(outgoing.durationFrames - 1))
    }

    /// Linked partners roll with their clip when they meet at the same edit.
    private func rollPairs(outgoing: Clip, incoming: Clip) -> (outgoing: [Clip], incoming: [Clip]) {
        let edit = outgoing.endFrame
        let outs = [outgoing] + linkedPartnerIds(of: outgoing.id).compactMap(clipFor(id:)).filter { $0.endFrame == edit }
        let ins = [incoming] + linkedPartnerIds(of: incoming.id).compactMap(clipFor(id:)).filter { $0.startFrame == edit }
        return (outs, ins)
    }

    // MARK: - Delete

    /// Final Cut Delete: primary storyline clips close up with the clips connected inside them; other clips lift out.
    func deleteSelectionClosingGaps() {
        let ids = expandToLinkGroup(selectedClipIds)
        guard !ids.isEmpty else { return }
        guard let primary = primaryStorylineTrackIndex else {
            removeClips(ids: ids)
            return
        }
        let primaryClips = timeline.tracks[primary].clips.filter { ids.contains($0.id) }
        guard !primaryClips.isEmpty else {
            removeClips(ids: ids)
            return
        }
        var rippleIds = expandToLinkGroup(Set(primaryClips.map(\.id)))
        for clip in primaryClips {
            for (ti, track) in timeline.tracks.enumerated() where ti != primary {
                for c in track.clips where c.startFrame >= clip.startFrame && c.endFrame <= clip.endFrame {
                    rippleIds.formUnion(expandToLinkGroup([c.id]))
                }
            }
        }
        let lifted = ids.subtracting(rippleIds)
        undo.perform("Delete") {
            if !lifted.isEmpty { removeClips(ids: lifted, prune: false) }
            selectedClipIds = rippleIds
            rippleDeleteSelectedClips()
        }
        selectedClipIds = []
    }

    func replaceSelectionWithGap() {
        removeClips(ids: selectedClipIds)
    }

    // MARK: - Clip state

    func toggleSelectedClipsEnabled() {
        let ids = expandToLinkGroup(Set(editTargetClipIds))
        guard !ids.isEmpty else { return }
        let enable = timeline.tracks.flatMap(\.clips).contains { ids.contains($0.id) && !$0.isEnabled }
        mutateClips(ids: ids, actionName: enable ? "Enable Clip" : "Disable Clip") {
            $0.disabled = enable ? nil : true
        }
    }

    // MARK: - Selection

    func selectClipAtPlayhead() {
        let frame = currentFrame
        guard let clip = timeline.tracks.lazy.compactMap({ $0.clips.first { $0.startFrame <= frame && frame < $0.endFrame } }).first
        else { return }
        selectedEdges = nil
        selectedClipIds = expandToLinkGroup([clip.id])
    }

    func setRangeToClip() {
        guard let id = editTargetClipIds.first, let clip = clipFor(id: id) else { return }
        setTimelineRange(startFrame: clip.startFrame, endFrame: clip.endFrame)
    }

    func deselectAll() {
        selectedClipIds = []
        selectedEdges = nil
        selectedGap = nil
        selectedTimelineMarkerIds = []
        clearTimelineRange()
        sourceRange = nil
    }

    /// Selects the neighbouring clip on the same track (horizontal) or on the track above or below.
    func selectNeighbour(_ command: EditorCommand) {
        guard let id = editTargetClipIds.first, let loc = findClip(id: id) else { return }
        let clips = timeline.tracks[loc.trackIndex].clips.sorted { $0.startFrame < $1.startFrame }
        let current = timeline.tracks[loc.trackIndex].clips[loc.clipIndex]
        let next: Clip?
        switch command {
        case .selectNextItem: next = clips.first { $0.startFrame >= current.endFrame }
        case .selectPreviousItem: next = clips.last { $0.endFrame <= current.startFrame }
        case .selectUpperItem, .selectLowerItem:
            let step = command == .selectUpperItem ? -1 : 1
            let frame = currentFrame
            var ti = loc.trackIndex + step
            var found: Clip?
            while timeline.tracks.indices.contains(ti), found == nil {
                found = timeline.tracks[ti].clips.first { $0.startFrame <= frame && frame < $0.endFrame }
                ti += step
            }
            next = found
        default: next = nil
        }
        guard let next else { return }
        selectedEdges = nil
        selectedClipIds = expandToLinkGroup([next.id])
    }

    // MARK: - Ranges

    var activeSourceAssetId: String? {
        if case .mediaAsset(let id, _, _) = activePreviewTab { return id }
        return nil
    }

    func markIn() {
        if let assetId = activeSourceAssetId {
            var range = sourceRange?.assetId == assetId ? sourceRange! : SourceRangeSelection(assetId: assetId)
            range.startFrame = sourcePlayheadFrame
            if let end = range.endFrame, end <= sourcePlayheadFrame { range.endFrame = nil }
            sourceRange = range
        } else {
            markTimelineRangeStart()
        }
    }

    func markOut() {
        if let assetId = activeSourceAssetId {
            var range = sourceRange?.assetId == assetId ? sourceRange! : SourceRangeSelection(assetId: assetId)
            range.endFrame = sourcePlayheadFrame
            if let start = range.startFrame, start >= sourcePlayheadFrame { range.startFrame = nil }
            sourceRange = range
        } else {
            markTimelineRangeEnd()
        }
    }

    func clearRange() {
        if let assetId = activeSourceAssetId, sourceRange?.assetId == assetId {
            sourceRange = nil
        } else {
            clearTimelineRange()
        }
    }

    // MARK: - Adding media (Q, W, E, D)

    enum StorylineEdit { case append, insert, connect, overwrite }

    /// Media for Q/W/E/D: the open source tab, else the media panel selection.
    private var editSourceAssets: [MediaAsset] {
        if let id = activeSourceAssetId, let asset = mediaAssetsById[id] { return [asset] }
        let ids = selectedMediaAssetIds
        return mediaAssets.filter { ids.contains($0.id) && $0.type != .subtitle }
    }

    private var editSourceSegments: [String: ClosedRange<Double>] {
        guard let range = sourceRange, let asset = mediaAssetsById[range.assetId] else { return [:] }
        let start = timeline.fps.seconds(forFrames: range.startFrame ?? 0)
        let end = range.endFrame.map { timeline.fps.seconds(forFrames: $0) } ?? asset.duration
        guard end > start else { return [:] }
        return [range.assetId: start...min(end, asset.duration)]
    }

    func editIntoStoryline(_ edit: StorylineEdit) {
        let assets = editSourceAssets
        guard !assets.isEmpty else {
            refuseWithToast(L10n.string("Select media in the Media panel first."))
            return
        }
        let segments = editSourceSegments
        let actionName: String = switch edit {
        case .append: "Append to Storyline"
        case .insert: "Insert"
        case .connect: "Connect"
        case .overwrite: "Overwrite"
        }
        undo.perform(actionName) {
            let primary = primaryStorylineTrackIndex ?? insertTrack(at: 0, type: .video)
            let frame = currentFrame
            switch edit {
            case .append:
                let end = timeline.tracks[primary].endFrame
                placeDroppedAssets(assets, cursor: .existingTrack(primary), atFrame: end, segments: segments, ripple: false)
            case .insert:
                if let straddler = primaryClip(at: frame), straddler.startFrame < frame {
                    splitClip(clipId: straddler.id, atFrame: frame)
                }
                placeDroppedAssets(assets, cursor: .existingTrack(primary), atFrame: frame, segments: segments, ripple: true)
            case .overwrite:
                placeDroppedAssets(assets, cursor: .existingTrack(primary), atFrame: frame, segments: segments, ripple: false)
            case .connect:
                let duration = assets.reduce(0) { $0 + clipDurationFrames(for: $1, segment: segments[$1.id]) }
                let track = connectedTrackIndex(above: primary, from: frame, duration: duration)
                placeDroppedAssets(assets, cursor: track, atFrame: frame, segments: segments, ripple: false)
            }
        }
    }

    /// The lowest track above the primary storyline with room, else a new one just above it.
    private func connectedTrackIndex(above primary: Int, from frame: Int, duration: Int) -> TrackDropTarget {
        let end = frame + duration
        for ti in stride(from: primary - 1, through: 0, by: -1) where timeline.tracks[ti].type.isVisual {
            if !timeline.tracks[ti].clips.contains(where: { $0.startFrame < end && $0.endFrame > frame }) {
                return .existingTrack(ti)
            }
        }
        return .newTrackAt(primary)
    }

    // MARK: - Clipboard and nesting

    func pasteAsConnected() {
        guard canPasteClips else { return }
        let primary = primaryStorylineTrackIndex ?? 0
        let duration = clipClipboard.map { $0.frameOffset + $0.clip.durationFrames }.max() ?? 0
        undo.perform("Paste Clips") {
            let track: Int = switch connectedTrackIndex(above: primary, from: currentFrame, duration: duration) {
            case .existingTrack(let index): index
            case .newTrackAt(let index): insertTrack(at: index, type: .video)
            }
            pasteClips(atTrack: track, atFrame: currentFrame)
        }
    }

    /// Duplicates the selection right after itself; refuses when that space is taken.
    func duplicateSelection() {
        let clips = timeline.tracks.flatMap(\.clips).filter { selectedClipIds.contains($0.id) }
        guard let start = clips.map(\.startFrame).min(), let end = clips.map(\.endFrame).max() else { return }
        let span = end - start
        let moves: [(clipId: String, toTrack: Int, toFrame: Int)] = clips.compactMap { clip in
            findClip(id: clip.id).map { (clip.id, $0.trackIndex, clip.startFrame + span) }
        }
        let blocked = moves.contains { move in
            guard let clip = clipFor(id: move.clipId) else { return true }
            return timeline.tracks[move.toTrack].clips.contains {
                !selectedClipIds.contains($0.id) && $0.startFrame < move.toFrame + clip.durationFrames && $0.endFrame > move.toFrame
            }
        }
        guard !blocked else {
            refuseWithToast(L10n.string("No room after the selection to duplicate it."))
            return
        }
        duplicateClipsToPositions(moves)
    }

    // MARK: - Playback

    func shuttle(forward: Bool) {
        let step = forward ? (shuttleStep > 0 ? min(shuttleStep * 2, 8) : 1) : (shuttleStep < 0 ? max(shuttleStep * 2, -8) : -1)
        guard let videoEngine else { return }
        if videoEngine.shuttle(rate: Float(step)) {
            shuttleStep = step
        } else {
            refuseWithToast(L10n.string("This clip can't play in reverse."))
        }
    }

    func stopPlayback() {
        shuttleStep = 0
        pause()
    }

    func togglePlayPause() {
        shuttleStep = 0
        togglePlayback()
    }

    func playReverse() {
        shuttleStep = 0
        shuttle(forward: false)
    }

    func playSelection() {
        let range = validSelectedTimelineRange.map { ($0.startFrame, $0.endFrame) }
            ?? editTargetClipIds.first.flatMap(clipFor(id:)).map { ($0.startFrame, $0.endFrame) }
        guard let (start, end) = range, let videoEngine else { return }
        shuttleStep = 0
        seekToFrame(start)
        videoEngine.shuttle(rate: 1, stoppingAt: end)
    }

    /// Clip boundaries on every track, sorted.
    var editPoints: [Int] {
        Set(timeline.tracks.flatMap(\.clips).flatMap { [$0.startFrame, $0.endFrame] }).sorted()
    }

    func goToEdit(next: Bool) {
        let frame = currentFrame
        let target = next ? editPoints.first { $0 > frame } : editPoints.last { $0 < frame }
        if let target { seekToFrame(target) }
    }

    func goToMarker(next: Bool) {
        let frame = currentFrame
        let starts = Set(timeline.markers.map(\.startFrame)).sorted()
        let target = next ? starts.first { $0 > frame } : starts.last { $0 < frame }
        if let target { seekToFrame(target) }
    }

    func deleteMarkerAtPlayhead() {
        if selectedTimelineMarkerIds.isEmpty {
            let frame = currentFrame
            guard let marker = timeline.markers.first(where: { $0.startFrame == frame }) else { return }
            selectedTimelineMarkerIds = [marker.id]
        }
        deleteSelectedTimelineMarker()
    }

    // MARK: - View

    func zoomTimeline(by factor: Double) {
        zoomScale = min(Zoom.max, max(minZoomScale, zoomScale * factor))
    }

    func zoomToFit() {
        zoomScale = minZoomScale
    }
}

extension EditorViewModel {
    /// Timeline snap targets, empty while snapping is off (N).
    func snapTargets(
        tracks: [Track],
        playheadFrame: Int = 0,
        excludeClipIds: Set<String> = [],
        includePlayhead: Bool = false,
        markerFrames: [Int] = [],
        beatFrames: ((Clip) -> [Int])? = nil,
        includeExcludedClipBeats: Bool = false
    ) -> [SnapEngine.SnapTarget] {
        guard snappingEnabled else { return [] }
        return SnapEngine.collectTargets(
            tracks: tracks, playheadFrame: playheadFrame, excludeClipIds: excludeClipIds,
            includePlayhead: includePlayhead, markerFrames: markerFrames, beatFrames: beatFrames,
            includeExcludedClipBeats: includeExcludedClipBeats
        )
    }
}

extension EditorViewModel {
    /// Moves primary storyline clips to the nearest edit point, closing the hole they leave; refuses unsafe cases.
    func magneticMove(clipIds: Set<String>, toFrame: Int) {
        guard let primary = primaryStorylineTrackIndex else { return }
        let shifting = Set(timeline.tracks.enumerated().filter { $0.offset == primary || $0.element.syncLocked }.map(\.element.id))
        if let reason = multicamManualRippleViolation(shiftingTrackIds: shifting, atFrame: toFrame) {
            refuseWithToast(reason)
            return
        }
        do {
            let tracks = try MagneticStoryline.move(tracks: timeline.tracks, primaryIndex: primary, clipIds: clipIds, toFrame: toFrame)
            guard tracks != timeline.tracks else { return }
            withTimelineSwap(actionName: clipIds.count == 1 ? "Move Clip" : "Move Clips") {
                timeline.tracks = tracks
            }
        } catch {
            refuseWithToast(error.message)
        }
    }

    /// Whether moving the clips onto `toTrack` at their new frames would cover any clip that isn't moving.
    func moveCollides(_ moves: [(clipId: String, toTrack: Int, toFrame: Int)]) -> Bool {
        let moving = Set(moves.map(\.clipId))
        return moves.contains { move in
            guard timeline.tracks.indices.contains(move.toTrack), let clip = clipFor(id: move.clipId) else { return false }
            let end = move.toFrame + clip.durationFrames
            return timeline.tracks[move.toTrack].clips.contains {
                !moving.contains($0.id) && $0.startFrame < end && $0.endFrame > move.toFrame
            }
        }
    }
}
