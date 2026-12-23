import Foundation
import Observation

/// Owns per-media motion analyses for one editor: loads them from disk or runs the analyzer one
/// file at a time, and reports status. Renders read `analyses`; missing entries render unstabilized.
@MainActor
@Observable
final class StabilizationService {
    enum Status: Equatable {
        case analyzing(progress: Double)
        case failed
    }

    private(set) var analyses: [String: StabilizationAnalysis] = [:]
    private(set) var statuses: [String: Status] = [:]

    /// Called after an analysis becomes available so the preview can pick it up.
    @ObservationIgnored var onAnalysisReady: (() -> Void)?

    @ObservationIgnored private var analyzedURLs: [String: URL] = [:]
    @ObservationIgnored private var pending: [(mediaRef: String, url: URL)] = []
    @ObservationIgnored private var running: (mediaRef: String, url: URL, task: Task<Void, Never>)?
    @ObservationIgnored private var waiters: [String: [UUID: CheckedContinuation<Void, Never>]] = [:]
    @ObservationIgnored private let storeDirectory: URL
    @ObservationIgnored private let analyze: @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> StabilizationAnalysis

    init(
        storeDirectory: URL = StabilizationStore.directory,
        analyze: @escaping @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> StabilizationAnalysis = {
            try await StabilizationAnalyzer.analyze(url: $0, progress: $1)
        }
    ) {
        self.storeDirectory = storeDirectory
        self.analyze = analyze
    }

    /// Idempotent: a ready, running, queued, or failed media file is left alone.
    func requestAnalysis(mediaRef: String, url: URL) {
        if analyzedURLs[mediaRef] != nil, analyzedURLs[mediaRef] != url {
            analyses[mediaRef] = nil
            analyzedURLs[mediaRef] = nil
            statuses[mediaRef] = nil
        }
        guard analyses[mediaRef] == nil, statuses[mediaRef] == nil else { return }
        statuses[mediaRef] = .analyzing(progress: 0)
        pending.append((mediaRef, url))
        startNextIfIdle()
    }

    /// Clears a failure so the next request runs the analysis again.
    func retry(mediaRef: String, url: URL) {
        if statuses[mediaRef] == .failed { statuses[mediaRef] = nil }
        requestAnalysis(mediaRef: mediaRef, url: url)
    }

    /// Suspends until each listed media file is ready or has failed, or the calling task is cancelled.
    func waitForAnalyses(of mediaRefs: Set<String>) async {
        for ref in mediaRefs {
            guard !Task.isCancelled else { return }
            guard case .analyzing = statuses[ref] else { continue }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    waiters[ref, default: [:]][id] = continuation
                    if Task.isCancelled { resumeWaiter(id, for: ref) }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.resumeWaiter(id, for: ref) }
            }
        }
    }

    private func resumeWaiter(_ id: UUID, for mediaRef: String) {
        waiters[mediaRef]?.removeValue(forKey: id)?.resume()
    }

    /// Ready analyses for `mediaRefs`, after waiting for any still running.
    func analyses(waitingFor mediaRefs: Set<String>) async -> [String: StabilizationAnalysis] {
        await waitForAnalyses(of: mediaRefs)
        return analyses.filter { mediaRefs.contains($0.key) }
    }

    func cancelAll() {
        running?.task.cancel()
        let refs = (running.map { [$0.mediaRef] } ?? []) + pending.map(\.mediaRef)
        running = nil
        pending.removeAll()
        for ref in refs { finish(ref, status: nil) }
    }

    private func startNextIfIdle() {
        guard running == nil, !pending.isEmpty else { return }
        let job = pending.removeFirst()
        let directory = storeDirectory
        let analyze = self.analyze
        let onProgress: @Sendable (Double) -> Void = { [weak self] progress in
            Task { @MainActor in self?.report(progress, for: job.mediaRef, url: job.url) }
        }
        let task = Task { [weak self] in
            let result = await Self.loadOrAnalyze(job.url, mediaRef: job.mediaRef, directory: directory,
                                                  analyze: analyze, progress: onProgress)
            self?.complete(job.mediaRef, url: job.url, result: result)
        }
        running = (job.mediaRef, job.url, task)
    }

    @concurrent
    private static func loadOrAnalyze(
        _ url: URL,
        mediaRef: String,
        directory: URL,
        analyze: @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> StabilizationAnalysis,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> Result<StabilizationAnalysis, Error> {
        do {
            let key = StabilizationStore.key(for: url)
            if let key, let cached = StabilizationStore.load(key: key, in: directory) { return .success(cached) }
            let analysis = try await analyze(url, progress)
            try Task.checkCancellation()
            if let key {
                do { try StabilizationStore.save(analysis, key: key, in: directory) } catch {
                    Log.preview.error("stabilization cache write failed mediaRef=\(mediaRef): \(error.localizedDescription)")
                }
            }
            return .success(analysis)
        } catch {
            return .failure(error)
        }
    }

    private func report(_ progress: Double, for mediaRef: String, url: URL) {
        guard running?.mediaRef == mediaRef, running?.url == url else { return }
        statuses[mediaRef] = .analyzing(progress: progress)
    }

    private func complete(_ mediaRef: String, url: URL, result: Result<StabilizationAnalysis, Error>) {
        guard running?.mediaRef == mediaRef, running?.url == url else { return }
        running = nil
        switch result {
        case .success(let analysis):
            analyses[mediaRef] = analysis
            analyzedURLs[mediaRef] = url
            finish(mediaRef, status: nil)
            onAnalysisReady?()
        case .failure(let error):
            if error is CancellationError {
                finish(mediaRef, status: nil)
            } else {
                Log.preview.error("stabilization analysis failed mediaRef=\(mediaRef): \(String(describing: error))")
                finish(mediaRef, status: .failed)
            }
        }
        startNextIfIdle()
    }

    private func finish(_ mediaRef: String, status: Status?) {
        statuses[mediaRef] = status
        for waiter in (waiters.removeValue(forKey: mediaRef) ?? [:]).values { waiter.resume() }
    }
}
