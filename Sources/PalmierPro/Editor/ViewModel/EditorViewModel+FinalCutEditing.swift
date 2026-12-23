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
            storylineTrim(clipId: clipId, edge: edge, delta: delta)
        } else {
            commitTrim(clipId: clipId, edge: edge, deltaFrames: delta, propagateToLinked: true)
        }
    }

    /// Ripple trims a primary storyline clip; connected clips follow and the layout never refuses for room.
    func storylineTrim(clipId: String, edge: TrimEdge, delta: Int) {
        switch storylineTrimEdit(clipId: clipId, edge: edge, delta: delta) {
        case .success(let edit): applyStorylineEdit(edit, actionName: "Ripple Trim")
        case .failure(let refusal): refuseWithToast(refusal.message)
        }
    }

    /// The layout edit for a ripple trim of a primary clip, clamped to the media every trimmed clip has.
    func storylineTrimEdit(clipId: String, edge: TrimEdge, delta: Int) -> Result<StorylineLayout.Edit, StorylineLayout.Refusal> {
        guard let lead = clipFor(id: clipId) else { return .failure(.nothingToMove) }
        let targets = rippleTrimTargets(clipId: clipId, edge: edge, propagateToLinked: true)
        var durationDelta = targets.map { rippleTrimDurationDelta(for: $0, edge: edge, delta: delta) }
            .min { abs($0) < abs($1) } ?? 0
        if durationDelta < 0 { durationDelta = max(durationDelta, -(targets.map { $0.durationFrames - 1 }.min() ?? 0)) }
        guard durationDelta != 0 else { return .failure(.notEnoughMedia) }
        var edit = StorylineLayout.Edit(map: StorylineLayout.trimming(lead.startFrame..<lead.endFrame, edge: edge, durationDelta: durationDelta))
        for clip in targets {
            let fields = trimValues(for: clip, edge: edge, delta: edge == .right ? durationDelta : -durationDelta)
            edit.resized[clip.id] = .init(trimStart: fields.trimStart, trimEnd: fields.trimEnd, duration: clip.durationFrames + durationDelta)
            edit.shifts[clip.id] = 0
        }
        return .success(edit)
    }

    /// Live drag preview of a storyline ripple trim, laid out by the same function the commit uses.
    func storylineTrimPreview(clipId: String, edge: TrimEdge, delta: Int) -> RippleTrimPlan? {
        guard delta != 0, case .success(let edit) = storylineTrimEdit(clipId: clipId, edge: edge, delta: delta),
              case .success(let tracks) = storylineLayout(edit) else { return nil }
        let before = Dictionary(timeline.tracks.flatMap(\.clips).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var shifts: [ClipShift] = []
        var resizes: [RippleTrimPlan.Resize] = []
        for clip in tracks.flatMap(\.clips) {
            guard let old = before[clip.id] else { continue }
            if clip.startFrame != old.startFrame { shifts.append(ClipShift(clipId: clip.id, newStartFrame: clip.startFrame)) }
            if let r = edit.resized[clip.id] { resizes.append(.init(clipId: clip.id, trimStart: r.trimStart, trimEnd: r.trimEnd, duration: r.duration)) }
        }
        let lead = edit.resized[clipId].map { $0.duration - (before[clipId]?.durationFrames ?? 0) } ?? 0
        return RippleTrimPlan(durationDelta: lead, resizes: resizes, shifts: shifts, blockedAtFrame: nil)
    }

    /// Length a ripple drop opens in the primary storyline; nil when the drop is not a storyline insert.
    func storylineInsertLength(dropPlan plan: DropPlan) -> Int? {
        guard isMagnetic, let primary = primaryStorylineTrackIndex, plan.visualTarget == .existingTrack(primary),
              plan.audioOnlyAssets.isEmpty, plan.visualDurationFrames > 0 else { return nil }
        return plan.visualDurationFrames
    }

    /// Drag preview of a storyline insert, laid out by the same edit the drop commits.
    func storylineInsertPreview(atFrame: Int, length: Int, primary: Int) -> RippleInsertPreviewPlan? {
        guard length > 0, case .success(let tracks) = storylineLayout(StorylineLayout.Edit(map: .ripple(from: atFrame, by: length))) else { return nil }
        let before = Dictionary(timeline.tracks.flatMap(\.clips).map { ($0.id, $0.startFrame) }, uniquingKeysWith: { a, _ in a })
        var shifts: [String: Int] = [:]
        for clip in tracks.flatMap(\.clips) {
            if let old = before[clip.id], old != clip.startFrame { shifts[clip.id] = clip.startFrame - old }
        }
        return RippleInsertPreviewPlan(
            gapRangesByTrackIndex: [primary: FrameRange(start: atFrame, end: atFrame + length)],
            newTrackGapRangesByTarget: [:],
            shiftDeltasByClipId: shifts
        )
    }

    /// Tracks after `edit`, or the refusal; shared by commits and live drag previews.
    func storylineLayout(_ edit: StorylineLayout.Edit) -> Result<[Track], StorylineLayout.Refusal> {
        guard let primary = primaryStorylineTrackIndex else { return .failure(.nothingToMove) }
        do { return .success(try StorylineLayout.apply(edit, to: timeline.tracks, primaryIndex: primary)) }
        catch { return .failure(error) }
    }

    /// Commits a storyline edit as one undo step, rippling markers by the same map; refuses with a toast.
    @discardableResult
    func applyStorylineEdit(_ edit: StorylineLayout.Edit, actionName: String) -> Bool {
        switch storylineLayout(edit) {
        case .failure(let refusal):
            refuseWithToast(refusal.message)
            return false
        case .success(let tracks):
            guard tracks != timeline.tracks else { return false }
            let markers = timeline.markers.map { marker -> TimelineMarker in
                var marker = marker
                marker.startFrame = edit.map.frame(marker.startFrame)
                return marker
            }
            withTimelineSwap(actionName: actionName) {
                timeline.tracks = tracks
                applyRippledMarkers(markers)
            }
            pruneSelectedEdges()
            return true
        }
    }

    /// Edge drags ripple with the Trim tool and on the primary storyline with the Select tool; Shift ripples anywhere but Position.
    func ripplesEdgeDrag(clipId: String, shift: Bool) -> Bool {
        switch toolMode {
        case .trim: true
        case .select: shift || isOnPrimaryStoryline(clipId)
        case .position, .blade, .range, .zoom, .hand: false
        }
    }

    /// Option [ and ] trim the selected clips under the playhead, else the topmost clip there, as Final Cut does.
    private func playheadTrimTargetIds(at frame: Int) -> [String] {
        let covers = { (id: String) in self.clipFor(id: id).map { $0.startFrame < frame && frame < $0.endFrame } ?? false }
        let selected = selectedClipIds.isEmpty ? [] : leadEditTargetIds.filter(covers)
        if !selected.isEmpty { return selected }
        let topmost = timeline.tracks.lazy.compactMap { $0.clips.first { covers($0.id) }?.id }.first
        return topmost.map { [$0] } ?? []
    }

    func trimStartToPlayhead() {
        let frame = currentFrame
        let targets = playheadTrimTargetIds(at: frame)
        guard !targets.isEmpty else { return }
        undo.perform("Trim Start") {
            for id in targets {
                guard let clip = clipFor(id: id) else { continue }
                trimEdge(clipId: id, edge: .left, delta: frame - clip.startFrame)
            }
        }
        if let start = clipFor(id: targets[0])?.startFrame { seekToFrame(start) }
    }

    func trimEndToPlayhead() {
        let frame = currentFrame
        let targets = playheadTrimTargetIds(at: frame)
        guard !targets.isEmpty else { return }
        undo.perform("Trim End") {
            for id in targets {
                guard let clip = clipFor(id: id) else { continue }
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

    /// Drops a selected edge whose clip is gone, and a roll whose clips no longer meet.
    func pruneSelectedEdges() {
        guard var edges = selectedEdges else { return }
        let outgoing = edges.outgoingClipId.flatMap(clipFor(id:))
        let incoming = edges.incomingClipId.flatMap(clipFor(id:))
        if outgoing == nil { edges.outgoingClipId = nil }
        if incoming == nil { edges.incomingClipId = nil }
        if let outgoing, let incoming, outgoing.endFrame != incoming.startFrame { edges = EdgeSelection() }
        selectedEdges = edges.outgoingClipId == nil && edges.incomingClipId == nil ? nil : edges
    }

    /// Nudges selected edges (trim or roll), else moves selected clips, by `frames`.
    /// With the Select tool a primary clip slides between its neighbours; elsewhere a collision moves to a free track.
    func nudge(by frames: Int) {
        if let edges = selectedEdges {
            moveEdges(edges, by: frames)
            return
        }
        let ids = expandToLinkGroup(selectedClipIds)
        guard !ids.isEmpty, let primary = primaryStorylineTrackIndex else { return }
        let primaryClips = timeline.tracks[primary].clips.filter { ids.contains($0.id) }.sorted { $0.startFrame < $1.startFrame }
        if isMagnetic, !primaryClips.isEmpty {
            switch slideEdit(primaryClips, by: frames) {
            case .success(let edit): applyStorylineEdit(edit, actionName: "Slide")
            case .failure(let refusal): refuseWithToast(refusal.message)
            }
            return
        }
        guard timeline.tracks.flatMap(\.clips).allSatisfy({ !ids.contains($0.id) || $0.startFrame + frames >= 0 }) else { return }
        if !isMagnetic {
            moveClips(timeline.tracks.enumerated().flatMap { ti, track in
                track.clips.filter { ids.contains($0.id) }.map { (clipId: $0.id, toTrack: ti, toFrame: $0.startFrame + frames) }
            })
            return
        }
        var edit = StorylineLayout.Edit()
        for id in ids { edit.shifts[id] = frames }
        applyStorylineEdit(edit, actionName: "Nudge")
    }

    /// Final Cut slide: adjacent primary clips move by `frames`, the neighbours on each side absorb it.
    func slideEdit(_ clips: [Clip], by frames: Int) -> Result<StorylineLayout.Edit, StorylineLayout.Refusal> {
        guard let primary = primaryStorylineTrackIndex, let first = clips.first, let last = clips.last else { return .failure(.nothingToMove) }
        for (a, b) in zip(clips, clips.dropFirst()) where a.endFrame != b.startFrame { return .failure(.notAdjacent) }
        let track = timeline.tracks[primary].clips
        let before = track.first { $0.endFrame == first.startFrame }
        let after = track.first { $0.startFrame == last.endFrame }
        let roomBefore = first.startFrame - (track.filter { $0.endFrame <= first.startFrame }.map(\.endFrame).max() ?? 0)
        let roomAfter = (track.filter { $0.startFrame >= last.endFrame }.map(\.startFrame).min() ?? Int.max) - last.endFrame
        var edit = StorylineLayout.Edit()
        edit.map = StorylineLayout.RippleMap(segments: [.init(range: first.startFrame..<last.endFrame, shift: frames)])
        func resize(_ clip: Clip, edge: TrimEdge, delta: Int) -> Bool {
            for c in [clip] + linkedPartnerIds(of: clip.id).compactMap(clipFor(id:)) {
                let durationDelta = rippleTrimDurationDelta(for: c, edge: edge, delta: delta)
                let wanted = edge == .right ? delta : -delta
                guard durationDelta == wanted, c.durationFrames + durationDelta >= 1 else { return false }
                let fields = trimValues(for: c, edge: edge, delta: delta)
                edit.resized[c.id] = .init(trimStart: fields.trimStart, trimEnd: fields.trimEnd, duration: c.durationFrames + durationDelta)
                edit.shifts[c.id] = edge == .left ? delta : 0
            }
            return true
        }
        if frames > 0 {
            if let after { guard resize(after, edge: .left, delta: frames) else { return .failure(.notEnoughMedia) } }
            else if roomAfter < frames { return .failure(.notEnoughMedia) }
            if let before, !resize(before, edge: .right, delta: frames) { return .failure(.notEnoughMedia) }
            if let after { edit.map.segments.append(.init(range: after.startFrame..<(after.startFrame + frames), shift: 0, clamp: (after.startFrame + frames)...(after.startFrame + frames))) }
        } else {
            if let before { guard resize(before, edge: .right, delta: frames) else { return .failure(.notEnoughMedia) } }
            else if roomBefore < -frames { return .failure(.notEnoughMedia) }
            if let after, !resize(after, edge: .left, delta: frames) { return .failure(.notEnoughMedia) }
            if let before { edit.map.segments.append(.init(range: (before.endFrame + frames)..<before.endFrame, shift: 0, clamp: (before.endFrame + frames - 1)...(before.endFrame + frames - 1))) }
        }
        return .success(edit)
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
        guard let edits = rollEdits(outgoingClipId: outgoingClipId, incomingClipId: incomingClipId, delta: delta) else { return }
        guard !edits.isEmpty else {
            refuseWithToast(StorylineLayout.Refusal.notEnoughMedia.message)
            return
        }
        undo.perform("Roll Edit") { trimClips(edits) }
    }

    /// Trims for a roll of both clips and their linked partners, clamped to the tightest media limit; nil if the clips don't meet.
    func rollEdits(outgoingClipId: String, incomingClipId: String, delta: Int) -> [(clipId: String, trimStartFrame: Int, trimEndFrame: Int)]? {
        guard let outgoing = clipFor(id: outgoingClipId), let incoming = clipFor(id: incomingClipId),
              outgoing.endFrame == incoming.startFrame else { return nil }
        let pairs = rollPairs(outgoing: outgoing, incoming: incoming)
        let limits = pairs.outgoing.flatMap { o in pairs.incoming.compactMap { Self.rollLimit(outgoing: o, incoming: $0, delta: delta) } }
        guard let limit = limits.min(by: { abs($0) < abs($1) }), limit != 0 else { return [] }
        return pairs.outgoing.map { clip in
            let v = trimValues(for: clip, edge: .right, delta: limit)
            return (clip.id, v.trimStart, v.trimEnd)
        } + pairs.incoming.map { clip in
            let v = trimValues(for: clip, edge: .left, delta: limit)
            return (clip.id, v.trimStart, v.trimEnd)
        }
    }

    /// Live drag preview of a roll, from the same trims the commit applies.
    func rollPreview(outgoingClipId: String, incomingClipId: String, delta: Int) -> RippleTrimPlan? {
        guard let edits = rollEdits(outgoingClipId: outgoingClipId, incomingClipId: incomingClipId, delta: delta), !edits.isEmpty else { return nil }
        var resizes: [RippleTrimPlan.Resize] = []
        var shifts: [ClipShift] = []
        for e in edits {
            guard let clip = clipFor(id: e.clipId) else { continue }
            let headShift = e.trimStartFrame - clip.trimStartFrame
            let tailShift = e.trimEndFrame - clip.trimEndFrame
            let startDelta = Int((Double(headShift) / max(clip.speed, 0.001)).rounded())
            let durationDelta = -Int((Double(headShift + tailShift) / max(clip.speed, 0.001)).rounded())
            resizes.append(.init(clipId: clip.id, trimStart: e.trimStartFrame, trimEnd: e.trimEndFrame, duration: clip.durationFrames + durationDelta))
            if startDelta != 0 { shifts.append(ClipShift(clipId: clip.id, newStartFrame: clip.startFrame + startDelta)) }
        }
        return RippleTrimPlan(durationDelta: 0, resizes: resizes, shifts: shifts, blockedAtFrame: nil)
    }

    /// The roll a Trim-tool drag on this edge starts: both edges of the edit are selected and the edge is one of them.
    func rollDragPair(clipId: String, edge: TrimEdge) -> (outgoing: String, incoming: String)? {
        guard toolMode == .trim, let edges = selectedEdges,
              let outgoing = edges.outgoingClipId, let incoming = edges.incomingClipId,
              (edge == .right && clipId == outgoing) || (edge == .left && clipId == incoming) else { return nil }
        return (outgoing, incoming)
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

    /// Final Cut Delete: primary clips close up and take the clips connected inside them; other selected clips lift out.
    func deleteSelectionClosingGaps() {
        let ids = expandToLinkGroup(selectedClipIds)
        guard !ids.isEmpty else { return }
        guard let primary = primaryStorylineTrackIndex,
              case let primaryClips = timeline.tracks[primary].clips.filter({ ids.contains($0.id) }),
              !primaryClips.isEmpty else {
            removeClips(ids: ids)
            return
        }
        var removed = ids
        for clip in primaryClips {
            for (ti, track) in timeline.tracks.enumerated() where ti != primary && track.syncLocked {
                for c in track.clips where c.startFrame >= clip.startFrame && c.endFrame <= clip.endFrame {
                    removed.formUnion(expandToLinkGroup([c.id]))
                }
            }
        }
        let edit = StorylineLayout.Edit(map: StorylineLayout.closing(primaryClips.map { $0.startFrame..<$0.endFrame }), removed: removed)
        if applyStorylineEdit(edit, actionName: "Delete") { selectedClipIds = [] }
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
                let length = assets.reduce(0) { $0 + clipDurationFrames(for: $1, segment: segments[$1.id]) }
                guard openStorylineSpace(at: frame, length: length) else { return }
                placeDroppedAssets(assets, cursor: .existingTrack(primary), atFrame: frame, segments: segments, ripple: false)
            case .overwrite:
                placeDroppedAssets(assets, cursor: .existingTrack(primary), atFrame: frame, segments: segments, ripple: false)
            case .connect:
                let duration = assets.reduce(0) { $0 + clipDurationFrames(for: $1, segment: segments[$1.id]) }
                let track = connectedTrackIndex(above: primary, from: frame, duration: duration)
                placeDroppedAssets(assets, cursor: track, atFrame: frame, segments: segments, ripple: false)
            }
        }
    }

    /// With the Select tool a drop onto the primary storyline inserts at the nearest edit point; nil means overwrite.
    func storylineDropFrame(cursor: TrackDropTarget, atFrame: Int) -> Int? {
        guard toolMode == .select, let primary = primaryStorylineTrackIndex, cursor == .existingTrack(primary) else { return nil }
        let boundaries = Set(timeline.tracks[primary].clips.flatMap { [$0.startFrame, $0.endFrame] } + [0])
        return boundaries.min { abs($0 - atFrame) < abs($1 - atFrame) || (abs($0 - atFrame) == abs($1 - atFrame) && $0 < $1) }
    }

    /// Splits the primary clip under `frame` and ripples everything from there by `length`; refuses multicam.
    @discardableResult
    func openStorylineSpace(at frame: Int, length: Int) -> Bool {
        guard length > 0 else { return false }
        let straddler = primaryClip(at: frame).flatMap { $0.startFrame < frame ? $0 : nil }
        if straddler?.multicamGroupId != nil {
            refuseWithToast(StorylineLayout.Refusal.multicam.message)
            return false
        }
        if case .failure(let refusal) = storylineLayout(StorylineLayout.Edit(map: .ripple(from: frame, by: length))) {
            refuseWithToast(refusal.message)
            return false
        }
        if let straddler { splitClip(clipId: straddler.id, atFrame: frame) }
        applyStorylineEdit(StorylineLayout.Edit(map: .ripple(from: frame, by: length)), actionName: "Insert")
        return true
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
        if isPlaying, shuttleStep == 0 { shuttleStep = forward ? 1 : 0 }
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
    /// Moves primary storyline clips to the nearest edit point, closing the hole they leave.
    func magneticMove(clipIds: Set<String>, toFrame: Int) {
        guard let primary = primaryStorylineTrackIndex else { return }
        do {
            guard let edit = try StorylineLayout.move(tracks: timeline.tracks, primaryIndex: primary, clipIds: clipIds, toFrame: toFrame) else { return }
            applyStorylineEdit(edit, actionName: clipIds.count == 1 ? "Move Clip" : "Move Clips")
        } catch {
            refuseWithToast(error.message)
        }
    }

    /// Select-tool drag: clips leaving the primary storyline close their hole and take their connected clips along,
    /// clips dropped onto it are inserted at the nearest edit point, and any other collision moves to a free track.
    func storylineMove(_ moves: [(clipId: String, toTrack: Int, toFrame: Int)]) {
        guard let primary = primaryStorylineTrackIndex, !moves.isEmpty else { return }
        if let reason = multicamMoveViolation(moves: moves) {
            refuseWithToast(reason)
            return
        }
        let original = timeline.tracks
        let trackIds = original.map(\.id)
        let movingIds = Set(moves.map(\.clipId))
        var moving: [(clip: Clip, track: String)] = []
        for move in moves {
            guard var clip = clipFor(id: move.clipId), original.indices.contains(move.toTrack) else { return }
            clip.startFrame = move.toFrame
            moving.append((clip, trackIds[move.toTrack]))
        }
        let lifted = original[primary].clips.filter { movingIds.contains($0.id) }
        let landing = moves.filter { $0.toTrack == primary && !lifted.map(\.id).contains($0.clipId) }
        var base = original
        for ti in base.indices { base[ti].clips.removeAll { movingIds.contains($0.id) } }
        var edit = StorylineLayout.Edit()
        if !lifted.isEmpty {
            let delta = (moves.first { $0.clipId == lifted[0].id }?.toFrame ?? lifted[0].startFrame) - lifted[0].startFrame
            edit.map = StorylineLayout.closing(lifted.map { $0.startFrame..<$0.endFrame })
            for clip in lifted {
                for (ti, track) in original.enumerated() where ti != primary && track.syncLocked {
                    for c in track.clips where !movingIds.contains(c.id) && clip.startFrame <= c.startFrame && c.startFrame < clip.endFrame {
                        edit.shifts[c.id] = delta
                    }
                }
            }
        }
        do {
            base = try StorylineLayout.apply(edit, to: base, primaryIndex: primary)
            if let first = landing.min(by: { $0.toFrame < $1.toFrame }) {
                let span = landing.compactMap { m in moving.first { $0.clip.id == m.clipId }.map { $0.clip.endFrame } }.max()! - first.toFrame
                let boundaries = Set(base[primary].clips.flatMap { [$0.startFrame, $0.endFrame] } + [0])
                let point = boundaries.min { abs($0 - first.toFrame) < abs($1 - first.toFrame) }!
                base = try StorylineLayout.apply(StorylineLayout.Edit(map: .ripple(from: point, by: span)), to: base, primaryIndex: primary)
                for i in moving.indices { moving[i].clip.startFrame += point - first.toFrame }
            }
        } catch {
            refuseWithToast(error.message)
            return
        }
        for entry in moving {
            guard let ti = base.firstIndex(where: { $0.id == entry.track }) else { return }
            base[ti].clips.append(entry.clip)
            base[ti].clips.sort { $0.startFrame < $1.startFrame }
        }
        let primaryNow = base.firstIndex { $0.id == trackIds[primary] } ?? primary
        let tracks = StorylineLayout.resolveOverlaps(base, primaryIndex: primaryNow, changed: movingIds)
        guard tracks != original else { return }
        withTimelineSwap(actionName: moves.count == 1 ? "Move Clip" : "Move Clips") { timeline.tracks = tracks }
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
