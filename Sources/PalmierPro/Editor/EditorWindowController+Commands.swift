import AppKit

/// Runs the commands in the shortcut table for the key handler and the menus.
extension EditorWindowController {
    func perform(_ command: EditorCommand) {
        let editor = editorViewModel
        switch command {
        case .selectTool: editor.toolMode = .select
        case .trimTool: editor.toolMode = .trim
        case .positionTool: editor.toolMode = .position
        case .bladeTool: editor.toolMode = .blade
        case .rangeTool: editor.toolMode = .range
        case .zoomTool: editor.toolMode = .zoom
        case .handTool: editor.toolMode = .hand
        case .bladeAtPlayhead: editor.bladeAtPlayhead()
        case .bladeAll: editor.bladeAll()
        case .appendToStoryline: editor.editIntoStoryline(.append)
        case .insertAtPlayhead: editor.editIntoStoryline(.insert)
        case .connectToStoryline: editor.editIntoStoryline(.connect)
        case .overwriteAtPlayhead: editor.editIntoStoryline(.overwrite)
        case .trimStartToPlayhead: editor.trimStartToPlayhead()
        case .trimEndToPlayhead: editor.trimEndToPlayhead()
        case .trimToRange: editor.trimToRange()
        case .selectLeftEdge, .selectRightEdge, .selectBothEdges: editor.selectEdges(command)
        case .nudgeLeft: editor.nudge(by: -1)
        case .nudgeRight: editor.nudge(by: 1)
        case .nudgeLeftMany: editor.nudge(by: -10)
        case .nudgeRightMany: editor.nudge(by: 10)
        case .extendEditToPlayhead: editor.extendEditToPlayhead()
        case .changeDuration: promptForDuration()
        case .rippleDelete:
            if !editor.selectedTimelineMarkerIds.isEmpty {
                editor.deleteSelectedTimelineMarker()
            } else if editor.selectedGap != nil {
                editor.rippleDeleteSelectedGap()
            } else {
                editor.deleteSelectionClosingGaps()
            }
        case .replaceWithGap:
            if !editor.selectedTimelineMarkerIds.isEmpty {
                editor.deleteSelectedTimelineMarker()
            } else {
                editor.replaceSelectionWithGap()
            }
        case .enableDisableClip: editor.toggleSelectedClipsEnabled()
        case .toggleSnapping: editor.snappingEnabled.toggle()
        case .selectClipAtPlayhead: editor.selectClipAtPlayhead()
        case .setRangeToClip: editor.setRangeToClip()
        case .markIn: editor.markIn()
        case .markOut: editor.markOut()
        case .clearRange: editor.clearRange()
        case .deselectAll: editor.deselectAll()
        case .duplicate: editor.duplicateSelection()
        case .pasteAsConnected: editor.pasteAsConnected()
        case .createCompoundClip: editor.nestSelectedClips()
        case .selectNextItem, .selectPreviousItem, .selectUpperItem, .selectLowerItem: editor.selectNeighbour(command)
        case .playPause: editor.togglePlayPause()
        case .playReverse: editor.playReverse()
        case .jogBackward: editor.shuttle(forward: false)
        case .stop: editor.stopPlayback()
        case .jogForward: editor.shuttle(forward: true)
        case .playSelection: editor.playSelection()
        case .stepBackward: editor.stepBackward()
        case .stepForward: editor.stepForward()
        case .jumpBackward10: editor.skipBackward(frames: 10)
        case .jumpForward10: editor.skipForward(frames: 10)
        case .previousEdit: editor.goToEdit(next: false)
        case .nextEdit: editor.goToEdit(next: true)
        case .goToStart: editor.seekToFrame(0)
        case .goToEnd: editor.seekToFrame(editor.timeline.totalFrames)
        case .previousMarker: editor.goToMarker(next: false)
        case .nextMarker: editor.goToMarker(next: true)
        case .addMarker: _ = editor.addTimelineMarkerAtSelection(presentingEditor: false)
        case .addAndEditMarker: _ = editor.addTimelineMarkerAtSelection(presentingEditor: true)
        case .deleteMarker: editor.deleteMarkerAtPlayhead()
        case .zoomToFit: editor.zoomToFit()
        case .zoomIn: editor.zoomTimeline(by: Zoom.toolbarStepFactor)
        case .zoomOut: editor.zoomTimeline(by: 1 / Zoom.toolbarStepFactor)
        case .goToTimeline: editor.focusedPanel = .timeline
        case .goToViewer: editor.focusedPanel = .preview
        case .toggleMediaPanel: editor.mediaPanelVisible.toggle()
        case .toggleInspector: editor.inspectorPanelVisible.toggle()
        case .toggleAgentPanel: editor.agentPanelVisible.toggle()
        case .defaultLayout: WorkspaceLayoutStore.shared.selection = .default
        case .maximizePanel: toggleMaximizePanelAction()
        case .importMedia: importMedia(nil)
        case .export: showExport(nil)
        case .newFolder: newMediaFolder(nil)
        case .enterFullScreen, .newProject, .openProject, .save, .saveAs, .undo, .redo, .cut, .copy, .paste,
             .selectAll, .settings, .quit, .keyboardShortcuts:
            break
        }
    }

    func validate(_ command: EditorCommand, menuItem: NSMenuItem) -> Bool {
        guard !isTextInputFocused, window?.attachedSheet == nil else { return false }
        let editor = editorViewModel
        switch command {
        case .selectTool: menuItem.state = editor.toolMode == .select ? .on : .off
        case .trimTool: menuItem.state = editor.toolMode == .trim ? .on : .off
        case .positionTool: menuItem.state = editor.toolMode == .position ? .on : .off
        case .bladeTool: menuItem.state = editor.toolMode == .blade ? .on : .off
        case .rangeTool: menuItem.state = editor.toolMode == .range ? .on : .off
        case .zoomTool: menuItem.state = editor.toolMode == .zoom ? .on : .off
        case .handTool: menuItem.state = editor.toolMode == .hand ? .on : .off
        case .toggleSnapping: menuItem.state = editor.snappingEnabled ? .on : .off
        case .pasteAsConnected: return editor.canPasteClips
        case .duplicate, .createCompoundClip: return !editor.selectedClipIds.isEmpty
        default: break
        }
        return true
    }

    /// Final Cut's Change Duration: type a duration in timecode or frames for the clip under edit.
    private func promptForDuration() {
        let editor = editorViewModel
        guard let window, let clipId = editor.editTargetClipIds.first, let clip = editor.clipFor(id: clipId) else { return }
        let fps = editor.timeline.fps
        let alert = NSAlert()
        alert.messageText = L10n.string("Change Duration")
        alert.informativeText = L10n.string("Enter a duration as timecode (HH:MM:SS:FF) or frames.")
        let field = NSTextField(string: DurationEntry.timecode(frames: clip.durationFrames, fps: fps.nominal))
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.string("Change"))
        alert.addButton(withTitle: L10n.string("Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn,
                  let frames = DurationEntry.frames(from: field.stringValue, fps: fps.nominal) else { return }
            editor.changeDuration(clipId: clipId, to: frames)
        }
    }
}

/// Parses and formats the Change Duration entry.
enum DurationEntry {
    static func frames(from text: String, fps: Int) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard fps > 0, !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count <= 4, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let values = parts.map { $0! }
        let multipliers = [fps * 3600, fps * 60, fps, 1].suffix(values.count)
        let (total, overflow) = zip(values, multipliers).reduce((0, false)) { acc, pair in
            let (product, o1) = pair.0.multipliedReportingOverflow(by: pair.1)
            let (sum, o2) = acc.0.addingReportingOverflow(product)
            return (sum, acc.1 || o1 || o2)
        }
        return !overflow && total > 0 ? total : nil
    }

    static func timecode(frames: Int, fps: Int) -> String {
        guard fps > 0 else { return String(frames) }
        let f = frames % fps
        let s = (frames / fps) % 60
        let m = (frames / (fps * 60)) % 60
        let h = frames / (fps * 3600)
        return String(format: "%02d:%02d:%02d:%02d", h, m, s, f)
    }
}
