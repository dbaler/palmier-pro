import Foundation

/// Every keyboard command, with Final Cut Pro's default keys. Menus, tooltips, the key handler and
/// the Keyboard Shortcuts window all read this one table.
enum EditorCommand: String, CaseIterable, Sendable {
    // Tools
    case selectTool, trimTool, positionTool, bladeTool, rangeTool, zoomTool, handTool

    // Editing
    case bladeAtPlayhead, bladeAll
    case appendToStoryline, insertAtPlayhead, connectToStoryline, overwriteAtPlayhead
    case trimStartToPlayhead, trimEndToPlayhead, trimToRange
    case selectLeftEdge, selectRightEdge, selectBothEdges
    case nudgeLeft, nudgeRight, nudgeLeftMany, nudgeRightMany
    case extendEditToPlayhead, changeDuration
    case rippleDelete, replaceWithGap
    case enableDisableClip, toggleSnapping
    case selectClipAtPlayhead, setRangeToClip, markIn, markOut, clearRange, deselectAll
    case duplicate, pasteAsConnected, createCompoundClip
    case selectNextItem, selectPreviousItem, selectUpperItem, selectLowerItem

    // Playback and navigation
    case playPause, playReverse, jogBackward, stop, jogForward, playSelection
    case stepBackward, stepForward, jumpBackward10, jumpForward10
    case previousEdit, nextEdit, goToStart, goToEnd, previousMarker, nextMarker

    // Markers
    case addMarker, addAndEditMarker, deleteMarker

    // View and panels
    case zoomToFit, zoomIn, zoomOut
    case goToTimeline, goToViewer, toggleMediaPanel, toggleInspector, toggleAgentPanel
    case defaultLayout, maximizePanel, enterFullScreen

    // File and standard
    case newProject, newFolder, openProject, save, saveAs, importMedia, export
    case undo, redo, cut, copy, paste, selectAll, settings, quit, keyboardShortcuts

    enum Group: CaseIterable {
        case tools, editing, trimming, marking, playback, view, file

        @MainActor var title: String {
            switch self {
            case .tools: L10n.string("Tools")
            case .editing: L10n.string("Editing")
            case .trimming: L10n.string("Trimming")
            case .marking: L10n.string("Marking")
            case .playback: L10n.string("Playback")
            case .view: L10n.string("View")
            case .file: L10n.string("File")
            }
        }
    }

    var group: Group {
        switch self {
        case .selectTool, .trimTool, .positionTool, .bladeTool, .rangeTool, .zoomTool, .handTool: .tools
        case .bladeAtPlayhead, .bladeAll, .appendToStoryline, .insertAtPlayhead, .connectToStoryline,
             .overwriteAtPlayhead, .rippleDelete, .replaceWithGap, .enableDisableClip, .toggleSnapping,
             .duplicate, .pasteAsConnected, .createCompoundClip, .selectNextItem, .selectPreviousItem,
             .selectUpperItem, .selectLowerItem, .undo, .redo, .cut, .copy, .paste, .selectAll,
             .selectClipAtPlayhead, .deselectAll:
            .editing
        case .trimStartToPlayhead, .trimEndToPlayhead, .trimToRange, .selectLeftEdge, .selectRightEdge,
             .selectBothEdges, .nudgeLeft, .nudgeRight, .nudgeLeftMany, .nudgeRightMany,
             .extendEditToPlayhead, .changeDuration:
            .trimming
        case .setRangeToClip, .markIn, .markOut, .clearRange, .addMarker, .addAndEditMarker, .deleteMarker:
            .marking
        case .playPause, .playReverse, .jogBackward, .stop, .jogForward, .playSelection, .stepBackward,
             .stepForward, .jumpBackward10, .jumpForward10, .previousEdit, .nextEdit, .goToStart, .goToEnd,
             .previousMarker, .nextMarker:
            .playback
        case .zoomToFit, .zoomIn, .zoomOut, .goToTimeline, .goToViewer, .toggleMediaPanel, .toggleInspector,
             .toggleAgentPanel, .defaultLayout, .maximizePanel, .enterFullScreen, .keyboardShortcuts:
            .view
        case .newProject, .newFolder, .openProject, .save, .saveAs, .importMedia, .export, .settings, .quit:
            .file
        }
    }

    /// First chord is the one menus and tooltips show; empty means menu only.
    var chords: [KeyChord] {
        switch self {
        case .selectTool: [.char("a")]
        case .trimTool: [.char("t")]
        case .positionTool: [.char("p")]
        case .bladeTool: [.char("b")]
        case .rangeTool: [.char("r")]
        case .zoomTool: [.char("z")]
        case .handTool: [.char("h")]
        case .bladeAtPlayhead: [.char("b", .command)]
        case .bladeAll: [.char("b", [.command, .shift])]
        case .appendToStoryline: [.char("e")]
        case .insertAtPlayhead: [.char("w")]
        case .connectToStoryline: [.char("q")]
        case .overwriteAtPlayhead: [.char("d")]
        case .trimStartToPlayhead: [.char("[", .option)]
        case .trimEndToPlayhead: [.char("]", .option)]
        case .trimToRange: [.char("\\", .option)]
        case .selectLeftEdge: [.char("[")]
        case .selectRightEdge: [.char("]")]
        case .selectBothEdges: [.char("\\")]
        case .nudgeLeft: [.char(",")]
        case .nudgeRight: [.char(".")]
        case .nudgeLeftMany: [.char(",", .shift)]
        case .nudgeRightMany: [.char(".", .shift)]
        case .extendEditToPlayhead: [.char("x", .shift)]
        case .changeDuration: [.char("d", .control)]
        case .rippleDelete: [KeyChord(.delete)]
        case .replaceWithGap: [KeyChord(.delete, .shift), KeyChord(.forwardDelete)]
        case .enableDisableClip: [.char("v")]
        case .toggleSnapping: [.char("n")]
        case .selectClipAtPlayhead: [.char("c")]
        case .setRangeToClip: [.char("x")]
        case .markIn: [.char("i"), .char("i", .control)]
        case .markOut: [.char("o"), .char("o", .control)]
        case .clearRange: [.char("x", .option)]
        case .deselectAll: [.char("a", [.command, .shift])]
        case .duplicate: [.char("d", .command)]
        case .pasteAsConnected: [.char("v", .option)]
        case .createCompoundClip: [.char("g", .option)]
        case .selectNextItem: [KeyChord(.right, .command)]
        case .selectPreviousItem: [KeyChord(.left, .command)]
        case .selectUpperItem: [KeyChord(.up, .command)]
        case .selectLowerItem: [KeyChord(.down, .command)]
        case .playPause: [KeyChord(.space), KeyChord(.space, .control)]
        case .playReverse: [KeyChord(.space, .shift)]
        case .jogBackward: [.char("j")]
        case .stop: [.char("k")]
        case .jogForward: [.char("l")]
        case .playSelection: [.char("/"), .char("/", .control)]
        case .stepBackward: [KeyChord(.left)]
        case .stepForward: [KeyChord(.right)]
        case .jumpBackward10: [KeyChord(.left, .shift)]
        case .jumpForward10: [KeyChord(.right, .shift)]
        case .previousEdit: [KeyChord(.up), .char(";")]
        case .nextEdit: [KeyChord(.down), .char("'")]
        case .goToStart: [KeyChord(.home)]
        case .goToEnd: [KeyChord(.end)]
        case .previousMarker: [.char(";", .control)]
        case .nextMarker: [.char("'", .control)]
        case .addMarker: [.char("m")]
        case .addAndEditMarker: [.char("m", .option)]
        case .deleteMarker: [.char("m", .control)]
        case .zoomToFit: [.char("z", .shift)]
        case .zoomIn: [.char("=", .command)]
        case .zoomOut: [.char("-", .command)]
        case .goToTimeline: [.char("2", .command)]
        case .goToViewer: [.char("3", .command)]
        case .toggleMediaPanel: [.char("1", .command)]
        case .toggleInspector: [.char("4", .command)]
        case .toggleAgentPanel: [.char("0", [.command, .option])]
        case .defaultLayout: [.char("0", .command)]
        case .maximizePanel: []
        case .enterFullScreen: [.char("f", [.command, .control])]
        case .newProject: [.char("n", .command)]
        case .newFolder: [.char("n", [.command, .shift])]
        case .openProject: [.char("o", .command)]
        case .save: [.char("s", .command)]
        case .saveAs: []
        case .importMedia: [.char("i", .command)]
        case .export: [.char("e", .command)]
        case .undo: [.char("z", .command)]
        case .redo: [.char("z", [.command, .shift])]
        case .cut: [.char("x", .command)]
        case .copy: [.char("c", .command)]
        case .paste: [.char("v", .command)]
        case .selectAll: [.char("a", .command)]
        case .settings: [.char(",", .command)]
        case .quit: [.char("q", .command)]
        case .keyboardShortcuts: [.char("/", [.command, .shift])]
        }
    }

    /// Final Cut Pro's command-set id with the same meaning, so tests can check the keys against it.
    var finalCutCommand: String? {
        switch self {
        case .selectTool: "SelectToolArrowOrRangeSelection"
        case .trimTool: "SelectToolTrim"
        case .positionTool: "SelectToolPlacement"
        case .bladeTool: "SelectToolBlade"
        case .rangeTool: "SelectToolRangeSelection"
        case .zoomTool: "SelectToolZoom"
        case .handTool: "SelectToolHand"
        case .bladeAtPlayhead: "BladeAtPlayhead"
        case .bladeAll: "BladeAll"
        case .appendToStoryline: "AppendWithSelectedMedia"
        case .insertAtPlayhead: "InsertMedia"
        case .connectToStoryline: "AnchorWithSelectedMedia"
        case .overwriteAtPlayhead: "OverwriteWithSelectedMedia"
        case .trimStartToPlayhead: "TrimStart"
        case .trimEndToPlayhead: "TrimEnd"
        case .trimToRange: "TrimSelection"
        case .selectLeftEdge: "SelectLeftEdge"
        case .selectRightEdge: "SelectRightEdge"
        case .selectBothEdges: "SelectLeftRightEdge"
        case .nudgeLeft: "NudgeLeft"
        case .nudgeRight: "NudgeRight"
        case .nudgeLeftMany: "NudgeLeftMany"
        case .nudgeRightMany: "NudgeRightMany"
        case .extendEditToPlayhead: "ExtendEdit"
        case .changeDuration: "ShowTimecodeEntryDuration"
        case .rippleDelete: "Delete"
        case .replaceWithGap: "ReplaceWithGap"
        case .enableDisableClip: "EnableOrDisableEdit"
        case .toggleSnapping: "ToggleSnapping"
        case .selectClipAtPlayhead: "SelectClipAtPlayhead"
        case .setRangeToClip: "SelectClip"
        case .markIn: "SetSelectionStart"
        case .markOut: "SetSelectionEnd"
        case .clearRange: "ClearSelection"
        case .deselectAll: "DeselectAll"
        case .duplicate: "Duplicate"
        case .pasteAsConnected: "PasteAsConnected"
        case .createCompoundClip: "CreateCompoundClip"
        case .selectNextItem: "SelectNextItem"
        case .selectPreviousItem: "SelectPreviousItem"
        case .selectUpperItem: "SelectUpperItem"
        case .selectLowerItem: "SelectLowerItem"
        case .playPause: "PlayPause"
        case .playReverse: "PlayReverse"
        case .jogBackward: "JogBackward"
        case .stop: "Stop"
        case .jogForward: "JogForward"
        case .playSelection: "PlaySelected"
        case .stepBackward: "JumpToPreviousFrame"
        case .stepForward: "JumpToNextFrame"
        case .jumpBackward10: "JumpBackward10Frames"
        case .jumpForward10: "JumpForward10Frames"
        case .previousEdit: "PreviousEdit"
        case .nextEdit: "NextEdit"
        case .goToStart: "JumpToStart"
        case .goToEnd: "JumpToEnd"
        case .previousMarker: "PreviousMarker"
        case .nextMarker: "NextMarker"
        case .addMarker: "AddMarker"
        case .addAndEditMarker: "AddAndEditMarker"
        case .deleteMarker: "DeleteMarker"
        case .zoomToFit: "ZoomToFit"
        case .zoomIn: "ZoomIn"
        case .zoomOut: "ZoomOut"
        case .goToTimeline: "GoToTimeline"
        case .goToViewer: "GoToViewer"
        case .toggleMediaPanel: "ToggleEventLibraryBrowser"
        case .toggleInspector: "ToggleInspector"
        case .defaultLayout: "DefaultLayout"
        case .newProject: "NewProject"
        case .newFolder: "NewFolder"
        case .openProject: "OpenLibrary"
        case .importMedia: "Import"
        case .export: "ShareDefaultDestination"
        case .undo: "UndoChanges"
        case .redo: "RedoChanges"
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .selectAll: "SelectAll"
        case .settings: "ShowPreferences"
        case .quit: "Quit"
        case .toggleAgentPanel, .maximizePanel, .enterFullScreen, .save, .saveAs, .keyboardShortcuts: nil
        }
    }

    /// Menus and the standard responder chain own these; the editor key handler leaves them alone.
    var isHandledByMenu: Bool {
        switch self {
        case .newProject, .newFolder, .openProject, .save, .saveAs, .undo, .redo, .cut, .copy, .paste,
             .selectAll, .settings, .quit, .keyboardShortcuts, .enterFullScreen:
            true
        default:
            false
        }
    }

    @MainActor var title: String {
        switch self {
        case .selectTool: L10n.string("Select Tool")
        case .trimTool: L10n.string("Trim Tool")
        case .positionTool: L10n.string("Position Tool")
        case .bladeTool: L10n.string("Blade Tool")
        case .rangeTool: L10n.string("Range Selection Tool")
        case .zoomTool: L10n.string("Zoom Tool")
        case .handTool: L10n.string("Hand Tool")
        case .bladeAtPlayhead: L10n.string("Blade")
        case .bladeAll: L10n.string("Blade All")
        case .appendToStoryline: L10n.string("Append to Storyline")
        case .insertAtPlayhead: L10n.string("Insert")
        case .connectToStoryline: L10n.string("Connect to Primary Storyline")
        case .overwriteAtPlayhead: L10n.string("Overwrite")
        case .trimStartToPlayhead: L10n.string("Trim Start")
        case .trimEndToPlayhead: L10n.string("Trim End")
        case .trimToRange: L10n.string("Trim to Selection")
        case .selectLeftEdge: L10n.string("Select Left Edge")
        case .selectRightEdge: L10n.string("Select Right Edge")
        case .selectBothEdges: L10n.string("Select Left and Right Edit Edges")
        case .nudgeLeft: L10n.string("Nudge Left")
        case .nudgeRight: L10n.string("Nudge Right")
        case .nudgeLeftMany: L10n.string("Nudge Left 10 Frames")
        case .nudgeRightMany: L10n.string("Nudge Right 10 Frames")
        case .extendEditToPlayhead: L10n.string("Extend Edit")
        case .changeDuration: L10n.string("Change Duration…")
        case .rippleDelete: L10n.string("Delete")
        case .replaceWithGap: L10n.string("Replace with Gap")
        case .enableDisableClip: L10n.string("Enable/Disable Clip")
        case .toggleSnapping: L10n.string("Snapping")
        case .selectClipAtPlayhead: L10n.string("Select Clip")
        case .setRangeToClip: L10n.string("Set Range to Clip")
        case .markIn: L10n.string("Set Range Start")
        case .markOut: L10n.string("Set Range End")
        case .clearRange: L10n.string("Clear Range")
        case .deselectAll: L10n.string("Deselect All")
        case .duplicate: L10n.string("Duplicate")
        case .pasteAsConnected: L10n.string("Paste as Connected Clip")
        case .createCompoundClip: L10n.string("New Compound Clip")
        case .selectNextItem: L10n.string("Select Next Clip")
        case .selectPreviousItem: L10n.string("Select Previous Clip")
        case .selectUpperItem: L10n.string("Select Clip Above")
        case .selectLowerItem: L10n.string("Select Clip Below")
        case .playPause: L10n.string("Play/Pause")
        case .playReverse: L10n.string("Play Reverse")
        case .jogBackward: L10n.string("Play Backward (Repeat to Speed Up)")
        case .stop: L10n.string("Stop")
        case .jogForward: L10n.string("Play Forward (Repeat to Speed Up)")
        case .playSelection: L10n.string("Play Selection")
        case .stepBackward: L10n.string("Previous Frame")
        case .stepForward: L10n.string("Next Frame")
        case .jumpBackward10: L10n.string("Back 10 Frames")
        case .jumpForward10: L10n.string("Forward 10 Frames")
        case .previousEdit: L10n.string("Previous Edit")
        case .nextEdit: L10n.string("Next Edit")
        case .goToStart: L10n.string("Go to Beginning")
        case .goToEnd: L10n.string("Go to End")
        case .previousMarker: L10n.string("Previous Marker")
        case .nextMarker: L10n.string("Next Marker")
        case .addMarker: L10n.string("Add Marker")
        case .addAndEditMarker: L10n.string("Add Marker and Modify")
        case .deleteMarker: L10n.string("Delete Marker")
        case .zoomToFit: L10n.string("Zoom to Fit")
        case .zoomIn: L10n.string("Zoom In")
        case .zoomOut: L10n.string("Zoom Out")
        case .goToTimeline: L10n.string("Go to Timeline")
        case .goToViewer: L10n.string("Go to Viewer")
        case .toggleMediaPanel: L10n.string("Media Panel")
        case .toggleInspector: L10n.string("Inspector Panel")
        case .toggleAgentPanel: L10n.string("Agent Panel")
        case .defaultLayout: L10n.string("Default Layout")
        case .maximizePanel: L10n.string("Maximize Focused Panel")
        case .enterFullScreen: L10n.string("Enter Full Screen")
        case .newProject: L10n.string("New")
        case .newFolder: L10n.string("New Folder")
        case .openProject: L10n.string("Open…")
        case .save: L10n.string("Save")
        case .saveAs: L10n.string("Save As…")
        case .importMedia: L10n.string("Import Media…")
        case .export: L10n.string("Export…")
        case .undo: L10n.string("Undo")
        case .redo: L10n.string("Redo")
        case .cut: L10n.string("Cut")
        case .copy: L10n.string("Copy")
        case .paste: L10n.string("Paste")
        case .selectAll: L10n.string("Select All")
        case .settings: L10n.string("Settings…")
        case .quit: L10n.string("Quit Palmier Pro")
        case .keyboardShortcuts: L10n.string("Keyboard Shortcuts")
        }
    }

    var primaryChord: KeyChord? { chords.first }

    /// Title with its key, for toolbar tooltips.
    @MainActor var tooltip: String {
        guard let chord = primaryChord else { return title }
        return "\(title) (\(chord.displayString))"
    }

    private static let byChord: [KeyChord: EditorCommand] = {
        var map: [KeyChord: EditorCommand] = [:]
        for command in allCases {
            for chord in command.chords { map[chord] = command }
        }
        return map
    }()

    static func command(for chord: KeyChord) -> EditorCommand? { byChord[chord] }
}
