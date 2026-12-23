import Foundation

/// Final Cut style storyline layout: one ripple map moves the primary storyline and every clip connected to it.
enum StorylineLayout {
    enum Refusal: Error, Equatable {
        case nothingToMove
        case notAdjacent
        case multicam
        case notEnoughMedia

        @MainActor var message: String {
            switch self {
            case .nothingToMove: L10n.string("Select a clip in the primary storyline to move.")
            case .notAdjacent: L10n.string("Only adjacent clips can move together in the primary storyline.")
            case .multicam: L10n.string("Multicam clips can't ripple separately. Split the multicam clips at the edit point first.")
            case .notEnoughMedia: L10n.string("Not enough media beyond the clip edges for this edit.")
            }
        }
    }

    /// Old timeline frames in `range` move by `shift`, then clamp into `clamp` when set.
    struct Segment: Equatable {
        let range: Range<Int>
        let shift: Int
        var clamp: ClosedRange<Int>?
    }

    /// Where every old timeline frame lands after a primary storyline edit; frames outside all segments stay.
    struct RippleMap: Equatable {
        var segments: [Segment] = []

        func frame(_ old: Int) -> Int {
            guard let segment = segments.first(where: { $0.range.contains(old) }) else { return old }
            let moved = old + segment.shift
            guard let clamp = segment.clamp else { return moved }
            return min(max(moved, clamp.lowerBound), clamp.upperBound)
        }

        /// Everything from `frame` on moves by `shift`.
        static func ripple(from frame: Int, by shift: Int) -> RippleMap {
            RippleMap(segments: [Segment(range: frame..<Int.max, shift: shift)])
        }
    }

    struct Resize: Equatable {
        let trimStart: Int
        let trimEnd: Int
        let duration: Int
    }

    /// One storyline edit: the ripple map plus the clips the edit removes, resizes or places explicitly.
    struct Edit: Equatable {
        var map = RippleMap()
        var removed: Set<String> = []
        var resized: [String: Resize] = [:]
        /// Start-frame shifts that override the map for a clip and its link group.
        var shifts: [String: Int] = [:]
    }

    /// Applies `edit`. Clips follow the shift of their link group's primary clip, else of their own start frame;
    /// tracks with sync lock off stay put. A clip that ends up overlapping another moves to a free or new track.
    static func apply(_ edit: Edit, to tracks: [Track], primaryIndex: Int) throws(Refusal) -> [Track] {
        guard tracks.indices.contains(primaryIndex) else { throw .nothingToMove }
        var result = tracks
        for ti in result.indices { result[ti].clips.removeAll { edit.removed.contains($0.id) } }

        let shift = shifts(for: edit, in: result, primaryIndex: primaryIndex)
        try checkMulticam(tracks: tracks, edit: edit, shift: shift)

        var changed = Set<String>()
        for ti in result.indices {
            for ci in result[ti].clips.indices {
                var clip = result[ti].clips[ci]
                if let r = edit.resized[clip.id] {
                    clip.trimStartFrame = r.trimStart
                    clip.trimEndFrame = r.trimEnd
                    clip.setDuration(r.duration)
                    changed.insert(clip.id)
                }
                if let d = shift[clip.id], d != 0 {
                    clip.startFrame += d
                    changed.insert(clip.id)
                }
                result[ti].clips[ci] = clip
            }
            result[ti].clips.sort { $0.startFrame < $1.startFrame }
        }
        return resolveOverlaps(result, primaryIndex: primaryIndex, changed: changed)
    }

    /// Start-frame shift per clip on the primary storyline, sync-locked tracks and link groups that touch them.
    static func shifts(for edit: Edit, in tracks: [Track], primaryIndex: Int) -> [String: Int] {
        var groups: [String: [(clip: Clip, track: Int)]] = [:]
        for (ti, track) in tracks.enumerated() {
            for clip in track.clips { if let g = clip.linkGroupId { groups[g, default: []].append((clip, ti)) } }
        }
        func own(_ clip: Clip) -> Int { edit.shifts[clip.id] ?? (edit.map.frame(clip.startFrame) - clip.startFrame) }
        var result: [String: Int] = [:]
        for (ti, track) in tracks.enumerated() {
            for clip in track.clips {
                if let g = clip.linkGroupId, let members = groups[g], members.count > 1 {
                    let anchor = members.first { $0.track == primaryIndex }
                        ?? members.min { $0.clip.startFrame < $1.clip.startFrame }!
                    let participates = members.contains { $0.track == primaryIndex || tracks[$0.track].syncLocked }
                    result[clip.id] = participates ? own(anchor.clip) : 0
                } else if ti == primaryIndex || track.syncLocked || edit.shifts[clip.id] != nil {
                    result[clip.id] = own(clip)
                }
            }
        }
        return result
    }

    /// A multicam group may only move as a whole: every angle by the same amount, resized together or not at all.
    private static func checkMulticam(tracks: [Track], edit: Edit, shift: [String: Int]) throws(Refusal) {
        var byGroup: [String: [Clip]] = [:]
        for clip in tracks.flatMap(\.clips) { if let g = clip.multicamGroupId { byGroup[g, default: []].append(clip) } }
        for clips in byGroup.values {
            let removed = clips.filter { edit.removed.contains($0.id) }.count
            let resized = clips.filter { edit.resized[$0.id] != nil }.count
            let moves = Set(clips.filter { !edit.removed.contains($0.id) }.map { shift[$0.id] ?? 0 })
            guard (removed == 0 || removed == clips.count), (resized == 0 || resized == clips.count), moves.count <= 1 else {
                throw .multicam
            }
        }
    }

    /// Moves clips that overlap on a track other than the primary to a free or new track of the same type.
    /// The clip that moved in this edit gives way; if both moved, the later one does.
    static func resolveOverlaps(_ tracks: [Track], primaryIndex: Int, changed: Set<String>) -> [Track] {
        var result = tracks
        var primary = primaryIndex
        var homeless: [(clip: Clip, track: Int)] = []
        for ti in result.indices where ti != primary {
            var kept: [Clip] = []
            for clip in result[ti].clips.sorted(by: { $0.startFrame < $1.startFrame }) {
                guard let last = kept.last, last.endFrame > clip.startFrame else {
                    kept.append(clip)
                    continue
                }
                if changed.contains(last.id) && !changed.contains(clip.id) {
                    homeless.append((kept.removeLast(), ti))
                    if let previous = kept.last, previous.endFrame > clip.startFrame {
                        homeless.append((clip, ti))
                        continue
                    }
                    kept.append(clip)
                } else {
                    homeless.append((clip, ti))
                }
            }
            result[ti].clips = kept
        }
        let homeIds = result.map(\.id)
        for entry in homeless {
            let home = result.firstIndex { $0.id == homeIds[entry.track] } ?? entry.track
            let destination = freeTrack(in: &result, near: home, for: entry.clip, primaryIndex: &primary)
            result[destination].clips.append(entry.clip)
            result[destination].clips.sort { $0.startFrame < $1.startFrame }
        }
        return result
    }

    private static func isFree(_ track: Track, for clip: Clip) -> Bool {
        !track.clips.contains { $0.startFrame < clip.endFrame && $0.endFrame > clip.startFrame }
    }

    /// The nearest track of the same type with room, away from the primary; else a new track beside `home`.
    private static func freeTrack(in tracks: inout [Track], near home: Int, for clip: Clip, primaryIndex: inout Int) -> Int {
        let type = tracks[home].type
        let candidates = tracks.indices
            .filter { $0 != primaryIndex && $0 != home && tracks[$0].type == type && tracks[$0].syncLocked == tracks[home].syncLocked }
            .sorted { abs($0 - home) < abs($1 - home) }
        if let index = candidates.first(where: { isFree(tracks[$0], for: clip) }) { return index }
        var track = Track(type: type)
        track.syncLocked = tracks[home].syncLocked
        if type == .audio {
            tracks.insert(track, at: home + 1)
            if home + 1 <= primaryIndex { primaryIndex += 1 }
            return home + 1
        }
        tracks.insert(track, at: home)
        if home <= primaryIndex { primaryIndex += 1 }
        return home
    }

    // MARK: - Edits

    /// Moves adjacent primary clips, with their connected clips, to the primary edit point nearest `toFrame`.
    static func move(tracks: [Track], primaryIndex: Int, clipIds: Set<String>, toFrame: Int) throws(Refusal) -> Edit? {
        guard tracks.indices.contains(primaryIndex) else { throw .nothingToMove }
        let moved = tracks[primaryIndex].clips.filter { clipIds.contains($0.id) }.sorted { $0.startFrame < $1.startFrame }
        guard let first = moved.first, let last = moved.last else { throw .nothingToMove }
        for (a, b) in zip(moved, moved.dropFirst()) where a.endFrame != b.startFrame { throw .notAdjacent }
        let start = first.startFrame, end = last.endFrame, length = end - start
        let boundaries = Set(tracks[primaryIndex].clips.filter { !clipIds.contains($0.id) }.flatMap { [$0.startFrame, $0.endFrame] } + [0])
        guard let target = boundaries.min(by: { abs($0 - toFrame) < abs($1 - toFrame) || (abs($0 - toFrame) == abs($1 - toFrame) && $0 < $1) })
        else { throw .nothingToMove }
        guard target != start, target != end else { return nil }
        let segments: [Segment] = target >= end
            ? [Segment(range: start..<end, shift: target - end), Segment(range: end..<target, shift: -length)]
            : [Segment(range: start..<end, shift: target - start), Segment(range: target..<start, shift: length)]
        return Edit(map: RippleMap(segments: segments))
    }

    /// Ripple map that closes each removed primary range; connected clips inside a range land at its edit point.
    static func closing(_ ranges: [Range<Int>]) -> RippleMap {
        var segments: [Segment] = []
        var removed = 0
        var previousEnd = Int.min
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if previousEnd != Int.min, previousEnd < range.lowerBound {
                segments.append(Segment(range: previousEnd..<range.lowerBound, shift: -removed))
            }
            let point = range.lowerBound - removed
            segments.append(Segment(range: range, shift: -removed, clamp: point...point))
            removed += range.count
            previousEnd = range.upperBound
        }
        if previousEnd != Int.min { segments.append(Segment(range: previousEnd..<Int.max, shift: -removed)) }
        return RippleMap(segments: segments)
    }

    /// Ripple map for trimming a primary clip spanning `clip` by `durationDelta` at `edge`.
    /// Connected clips keep their place in the picture; ones on a trimmed-away part land on the nearest remaining frame.
    static func trimming(_ clip: Range<Int>, edge: EditorViewModel.TrimEdge, durationDelta: Int) -> RippleMap {
        let newLast = clip.upperBound + durationDelta - 1
        var segments: [Segment] = []
        switch edge {
        case .left:
            segments.append(Segment(range: clip, shift: durationDelta, clamp: clip.lowerBound...max(clip.lowerBound, newLast)))
        case .right:
            if durationDelta < 0 {
                segments.append(Segment(range: (clip.upperBound + durationDelta)..<clip.upperBound, shift: 0, clamp: newLast...newLast))
            }
        }
        segments.append(Segment(range: clip.upperBound..<Int.max, shift: durationDelta))
        return RippleMap(segments: segments)
    }
}
