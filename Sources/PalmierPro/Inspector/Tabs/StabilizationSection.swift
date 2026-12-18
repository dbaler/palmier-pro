import SwiftUI

extension InspectorView {

    @ViewBuilder
    func stabilizationSection(clips: [Clip]) -> some View {
        let videos = clips.filter(\.supportsStabilization)
        if !videos.isEmpty {
            let ids = Set(videos.map(\.id))
            let allOn = videos.allSatisfy { $0.stabilization != nil }
            EditorPanelGroup(
                L10n.string("Stabilization"),
                contentSpacing: AppTheme.Spacing.smMd,
                onReset: {
                    editor.updateStabilization(clipIds: ids, actionName: "Reset Stabilization") { _ in nil }
                }
            ) {
                propertyRow(label: L10n.string("Stabilize")) {
                    Toggle(String(), isOn: Binding(
                        get: { allOn },
                        set: { enabled in
                            editor.updateStabilization(
                                clipIds: ids,
                                actionName: enabled ? "Enable Stabilization" : "Disable Stabilization"
                            ) { current in enabled ? (current ?? Stabilization()) : nil }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel(L10n.string("Stabilize"))
                }
                .frame(height: AppTheme.EditorPanel.fieldMinHeight)
                .help(L10n.string("Smooths camera shake using on-device motion analysis. Final Cut Pro exports use its own stabilization."))
                if allOn {
                    stabilizationModeRow(videos: videos, ids: ids)
                    if sharedClipValue(videos, { $0.stabilization?.mode }).flatMap({ $0 }) != .locked {
                        stabilizationValueRow(
                            label: L10n.string("Smoothness"),
                            videos: videos,
                            ids: ids,
                            keyPath: \.smoothness,
                            range: Stabilization.smoothnessRange,
                            actionName: "Change Stabilization Smoothness"
                        )
                    }
                    stabilizationValueRow(
                        label: L10n.string("Crop Limit"),
                        videos: videos,
                        ids: ids,
                        keyPath: \.cropLimit,
                        range: Stabilization.cropLimitRange,
                        actionName: "Change Stabilization Crop Limit"
                    )
                    StabilizationStatusRow(mediaRefs: Set(videos.map(\.mediaRef)))
                }
            }
        }
    }

    private func stabilizationModeRow(videos: [Clip], ids: Set<String>) -> some View {
        let mode = sharedClipValue(videos) { $0.stabilization?.mode }.flatMap { $0 }
        return propertyRow(label: L10n.string("Mode")) {
            Menu {
                ForEach(Stabilization.Mode.allCases, id: \.self) { m in
                    Button(L10n.string(key: m.displayName)) {
                        editor.updateStabilization(clipIds: ids, actionName: "Change Stabilization Mode") {
                            $0.map { var s = $0; s.mode = m; return s }
                        }
                    }
                }
            } label: {
                EditorMenuValue(text: mode.map { L10n.string(key: $0.displayName) } ?? "—")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().focusable(false)
        }
        .frame(height: AppTheme.EditorPanel.fieldMinHeight)
    }

    private func stabilizationValueRow(
        label: String,
        videos: [Clip],
        ids: Set<String>,
        keyPath: WritableKeyPath<Stabilization, Double>,
        range: ClosedRange<Double>,
        actionName: String
    ) -> some View {
        propertyRow(label: label) {
            ScrubbableNumberField(
                value: sharedClipValue(videos) { $0.stabilization?[keyPath: keyPath] }.flatMap { $0 },
                range: range,
                displayMultiplier: 100,
                format: "%.0f",
                valueSuffix: "%",
                fieldWidth: AppTheme.EditorPanel.numericFieldWidth
            ) { newValue in
                editor.updateStabilization(clipIds: ids, actionName: actionName) {
                    $0.map { var s = $0; s[keyPath: keyPath] = newValue; return s }
                }
            }
        }
        .frame(height: AppTheme.EditorPanel.fieldMinHeight)
    }
}

/// Own view so analysis progress only invalidates this row.
private struct StabilizationStatusRow: View {
    @Environment(EditorViewModel.self) private var editor
    let mediaRefs: Set<String>

    var body: some View {
        let statuses = mediaRefs.compactMap { editor.stabilization.statuses[$0] }
        let failedRefs = mediaRefs.filter { editor.stabilization.statuses[$0] == .failed }
        let progress = statuses.compactMap { status -> Double? in
            if case .analyzing(let p) = status { return p }
            return nil
        }
        if !progress.isEmpty {
            HStack(spacing: AppTheme.Spacing.xs) {
                ProgressView(value: progress.reduce(0, +) / Double(progress.count))
                    .controlSize(.small)
                Text(L10n.string("Analyzing motion…"))
                    .font(.system(size: AppTheme.FontSize.xs))
                    .foregroundStyle(AppTheme.Text.mutedColor)
                    .fixedSize()
            }
        } else if !failedRefs.isEmpty {
            HStack(spacing: AppTheme.Spacing.xs) {
                Text(L10n.string("Motion analysis failed. Playback is unstabilized."))
                    .font(.system(size: AppTheme.FontSize.xs))
                    .foregroundStyle(AppTheme.Status.errorColor)
                Spacer(minLength: AppTheme.Spacing.zero)
                Button(L10n.string("Retry")) {
                    for ref in failedRefs { editor.retryStabilizationAnalysis(mediaRef: ref) }
                }
                .controlSize(.small)
            }
        }
    }
}
