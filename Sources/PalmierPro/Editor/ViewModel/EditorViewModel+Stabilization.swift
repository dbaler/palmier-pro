import Foundation

/// Machine-facing analysis state reported to the Agent.
enum StabilizationAnalysisState: String {
    case ready, analyzing, failed, queued, mediaMissing
}

extension EditorViewModel {
    func stabilizationAnalysisState(of clip: Clip) -> StabilizationAnalysisState? {
        guard clip.stabilization != nil, clip.supportsStabilization else { return nil }
        if stabilization.analyses[clip.mediaRef] != nil { return .ready }
        switch stabilization.statuses[clip.mediaRef] {
        case .analyzing: return .analyzing
        case .failed: return .failed
        case nil:
            let missing = missingMediaRefs.contains(clip.mediaRef) || mediaResolver.expectedURL(for: clip.mediaRef) == nil
            return missing ? .mediaMissing : .queued
        }
    }

    /// Clips `updateStabilization` would change; unsupported and unchanged clips are left out.
    func stabilizationTargets(
        clipIds: Set<String>,
        _ update: (Stabilization?) -> Stabilization?
    ) -> Set<String> {
        Set(clipIds.filter { id in
            guard let clip = clipFor(id: id), clip.supportsStabilization else { return false }
            return update(clip.stabilization) != clip.stabilization
        })
    }

    /// One undoable action across clips; `update` returns nil to turn stabilization off.
    @discardableResult
    func updateStabilization(
        clipIds: Set<String>,
        actionName: String,
        _ update: (Stabilization?) -> Stabilization?
    ) -> Set<String> {
        let targets = stabilizationTargets(clipIds: clipIds, update)
        guard !targets.isEmpty else { return [] }
        mutateClips(ids: targets, actionName: actionName) { $0.stabilization = update($0.stabilization) }
        return targets
    }

    func requestPendingStabilizationAnalyses() {
        var refs = Set<String>()
        for timeline in timelines {
            for track in timeline.tracks {
                for clip in track.clips where clip.stabilization != nil && clip.supportsStabilization {
                    refs.insert(clip.mediaRef)
                }
            }
        }
        // expectedURL avoids main-thread file checks; a vanished file fails in the background analysis.
        for ref in refs where !missingMediaRefs.contains(ref) {
            guard let url = mediaResolver.expectedURL(for: ref) else { continue }
            stabilization.requestAnalysis(mediaRef: ref, url: url)
        }
    }

    func retryStabilizationAnalysis(mediaRef: String) {
        guard let url = mediaResolver.expectedURL(for: mediaRef) else { return }
        stabilization.retry(mediaRef: mediaRef, url: url)
    }

    /// Media refs of stabilized clips reachable from `timeline`, for renders that must wait on analysis.
    func stabilizedMediaRefs(in timeline: Timeline) -> Set<String> {
        let all = [timeline] + timeline.reachableTimelines(resolve: { self.timeline(for: $0) })
        return Set(all.flatMap(\.tracks).flatMap(\.clips)
            .filter { $0.stabilization != nil && $0.supportsStabilization }
            .map(\.mediaRef))
    }
}
