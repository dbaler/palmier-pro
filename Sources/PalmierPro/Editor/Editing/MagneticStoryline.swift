import Foundation

/// Final Cut style editing on the primary storyline: clips close up behind a move and open space where it lands.
enum MagneticStoryline {
    enum Refusal: Error, Equatable {
        case nothingToMove
        case notAdjacent
        case multicam
        case clipSpansEdit(trackIndex: Int)

        @MainActor var message: String {
            switch self {
            case .nothingToMove: L10n.string("Select a clip in the primary storyline to move.")
            case .notAdjacent: L10n.string("Only adjacent clips can move together in the primary storyline.")
            case .multicam: L10n.string("Multicam clips can't move in the primary storyline.")
            case .clipSpansEdit: L10n.string("Can't move: a clip on another track spans the edit.")
            }
        }
    }

    /// Clips off the primary storyline that start inside `span`; Final Cut treats them as connected.
    static func connectedClipIds(in tracks: [Track], primaryIndex: Int, span: Range<Int>) -> Set<String> {
        var ids = Set<String>()
        for (ti, track) in tracks.enumerated() where ti != primaryIndex {
            for clip in track.clips where span.contains(clip.startFrame) { ids.insert(clip.id) }
        }
        return ids
    }

    /// Moves adjacent primary clips (and their connected clips) to the primary edit point nearest `toFrame`.
    static func move(tracks: [Track], primaryIndex: Int, clipIds: Set<String>, toFrame: Int) throws(Refusal) -> [Track] {
        guard tracks.indices.contains(primaryIndex) else { throw .nothingToMove }
        let moved = tracks[primaryIndex].clips
            .filter { clipIds.contains($0.id) }
            .sorted { $0.startFrame < $1.startFrame }
        guard let first = moved.first, let last = moved.last else { throw .nothingToMove }
        for (a, b) in zip(moved, moved.dropFirst()) where a.endFrame != b.startFrame { throw .notAdjacent }

        let start = first.startFrame
        let end = last.endFrame
        let length = end - start
        let connectedIds = connectedClipIds(in: tracks, primaryIndex: primaryIndex, span: start..<end)
            .union(clipIds)
        let travelling = tracks.flatMap(\.clips).filter { connectedIds.contains($0.id) }
        guard !travelling.contains(where: { $0.multicamGroupId != nil }) else { throw .multicam }

        let boundaries = Set(tracks[primaryIndex].clips
            .filter { !clipIds.contains($0.id) }
            .flatMap { [$0.startFrame, $0.endFrame] } + [0])
        guard let target = boundaries.min(by: { abs($0 - toFrame) < abs($1 - toFrame) || (abs($0 - toFrame) == abs($1 - toFrame) && $0 < $1) })
        else { throw .nothingToMove }
        guard target != start, target != end else { return tracks }
        let insertFrame = target >= end ? target - length : target

        var result = tracks
        let original: [String: (track: Int, clip: Clip)] = Dictionary(uniqueKeysWithValues:
            tracks.enumerated().flatMap { ti, t in t.clips.compactMap { connectedIds.contains($0.id) ? ($0.id, (ti, $0)) : nil } })
        for ti in result.indices { result[ti].clips.removeAll { connectedIds.contains($0.id) } }

        let shifting = result.indices.filter { $0 == primaryIndex || result[$0].syncLocked }
        for ti in shifting {
            if ti != primaryIndex, result[ti].clips.contains(where: { $0.startFrame < end && $0.endFrame > start }) {
                throw .clipSpansEdit(trackIndex: ti)
            }
            for ci in result[ti].clips.indices where result[ti].clips[ci].startFrame >= end {
                result[ti].clips[ci].startFrame -= length
            }
        }
        for ti in shifting {
            if ti != primaryIndex, result[ti].clips.contains(where: { $0.startFrame < insertFrame && $0.endFrame > insertFrame }) {
                throw .clipSpansEdit(trackIndex: ti)
            }
            for ci in result[ti].clips.indices where result[ti].clips[ci].startFrame >= insertFrame {
                result[ti].clips[ci].startFrame += length
            }
        }

        var primary = primaryIndex
        for (_, entry) in original.sorted(by: { $0.value.clip.startFrame < $1.value.clip.startFrame }) {
            var clip = entry.clip
            clip.startFrame = insertFrame + (clip.startFrame - start)
            let home = entry.track >= primaryIndex ? entry.track + primary - primaryIndex : entry.track
            let destination = home == primary || isFree(result[home], for: clip)
                ? home
                : freeTrack(in: &result, like: result[home].type, for: clip, primaryIndex: &primary)
            result[destination].clips.append(clip)
        }
        for ti in result.indices { result[ti].clips.sort { $0.startFrame < $1.startFrame } }
        return result
    }

    private static func isFree(_ track: Track, for clip: Clip) -> Bool {
        !track.clips.contains { $0.startFrame < clip.endFrame && $0.endFrame > clip.startFrame }
    }

    /// A track of `type` with room for `clip`, other than the primary; adds one beside the primary when none has room.
    private static func freeTrack(in tracks: inout [Track], like type: ClipType, for clip: Clip, primaryIndex: inout Int) -> Int {
        if let index = tracks.indices.first(where: { $0 != primaryIndex && tracks[$0].type == type && isFree(tracks[$0], for: clip) }) {
            return index
        }
        if type == .audio {
            tracks.append(Track(type: .audio))
            return tracks.count - 1
        }
        tracks.insert(Track(type: type), at: primaryIndex)
        primaryIndex += 1
        return primaryIndex - 1
    }
}
