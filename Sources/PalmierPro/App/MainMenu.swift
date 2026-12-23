import AppKit

/// Builds the application main menu with keyboard shortcuts.
/// Called from AppDelegate to wire shortcuts into the responder chain.
@MainActor
enum MainMenuBuilder {

    static func buildMenu() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenu())
        mainMenu.addItem(fileMenu())
        mainMenu.addItem(editMenu())
        mainMenu.addItem(clipMenu())
        mainMenu.addItem(markMenu())
        mainMenu.addItem(viewMenu())
        mainMenu.addItem(helpMenu())
        return mainMenu
    }

    /// A menu item titled and keyed from the shortcut table.
    static func item(_ command: EditorCommand, action: Selector? = #selector(EditorActions.performEditorCommand(_:))) -> NSMenuItem {
        let item = NSMenuItem(title: command.title, action: action, keyEquivalent: command.primaryChord?.menuKeyEquivalent ?? "")
        item.keyEquivalentModifierMask = command.primaryChord?.menuModifierMask ?? []
        item.representedObject = command.rawValue
        return item
    }

    private static func menu(_ title: String, _ entries: [NSMenuItem?]) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        for entry in entries { menu.addItem(entry ?? .separator()) }
        item.submenu = menu
        return item
    }

    private static func items(_ commands: [EditorCommand]) -> [NSMenuItem?] { commands.map { item($0) } }

    // MARK: - App menu

    private static func appMenu() -> NSMenuItem {
        let updatesItem = NSMenuItem(title: L10n.string("Check for Updates…"), action: #selector(Updater.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = Updater.shared
        return menu(AppIdentity.name, [
            NSMenuItem(title: L10n.string("About Palmier Pro"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            nil, updatesItem, nil,
            item(.settings, action: #selector(AppDelegate.showSettings(_:))),
            nil,
            item(.quit, action: #selector(NSApplication.terminate(_:))),
        ])
    }

    // MARK: - File menu

    private static func fileMenu() -> NSMenuItem {
        let newItem = item(.newProject, action: #selector(AppDelegate.newProject(_:)))
        newItem.target = NSApp.delegate
        let openItem = item(.openProject, action: #selector(AppDelegate.openProject(_:)))
        openItem.target = NSApp.delegate
        let saveAs = item(.saveAs, action: #selector(NSDocument.saveAs(_:)))
        saveAs.keyEquivalent = "S"
        saveAs.keyEquivalentModifierMask = [.command]
        return menu(L10n.string("File"), [
            newItem,
            item(.newFolder, action: #selector(EditorActions.newMediaFolder(_:))),
            openItem,
            nil,
            item(.save, action: #selector(NSDocument.save(_:))),
            saveAs,
            nil,
            item(.importMedia, action: #selector(EditorActions.importMedia(_:))),
            nil,
            item(.export, action: #selector(EditorActions.showExport(_:))),
        ])
    }

    // MARK: - Edit menu

    private static func editMenu() -> NSMenuItem {
        menu(L10n.string("Edit"), [
            item(.undo, action: Selector(("undo:"))),
            item(.redo, action: Selector(("redo:"))),
            nil,
            item(.cut, action: #selector(NSText.cut(_:))),
            item(.copy, action: #selector(NSText.copy(_:))),
            item(.paste, action: #selector(NSText.paste(_:))),
            item(.pasteAsConnected),
            item(.duplicate),
            nil,
            item(.selectAll, action: #selector(NSText.selectAll(_:))),
            item(.deselectAll),
            item(.selectClipAtPlayhead),
            NSMenuItem(title: L10n.string("Select Forward on Track"), action: #selector(EditorActions.selectForwardOnTrack(_:)), keyEquivalent: ""),
            NSMenuItem(title: L10n.string("Select Forward on All Tracks"), action: #selector(EditorActions.selectForwardOnAllTracks(_:)), keyEquivalent: ""),
            nil,
            item(.rippleDelete),
            item(.replaceWithGap),
            nil,
            item(.toggleSnapping),
            NSMenuItem(title: L10n.string("Ripple Timeline Markers"), action: #selector(EditorActions.toggleRippleTimelineMarkers(_:)), keyEquivalent: ""),
        ])
    }

    // MARK: - Clip menu

    private static func clipMenu() -> NSMenuItem {
        menu(L10n.string("Clip"), items([
            .selectTool, .trimTool, .positionTool, .bladeTool, .rangeTool, .zoomTool, .handTool,
        ]) + [nil] + items([
            .connectToStoryline, .insertAtPlayhead, .appendToStoryline, .overwriteAtPlayhead,
        ]) + [nil] + items([
            .bladeAtPlayhead, .bladeAll,
        ]) + [nil] + items([
            .trimStartToPlayhead, .trimEndToPlayhead, .trimToRange, .extendEditToPlayhead, .changeDuration,
        ]) + [nil] + items([
            .selectLeftEdge, .selectRightEdge, .selectBothEdges,
            .nudgeLeft, .nudgeRight, .nudgeLeftMany, .nudgeRightMany,
        ]) + [nil] + items([
            .selectPreviousItem, .selectNextItem, .selectUpperItem, .selectLowerItem,
        ]) + [nil] + items([
            .enableDisableClip, .createCompoundClip,
        ]))
    }

    // MARK: - Mark menu

    private static func markMenu() -> NSMenuItem {
        menu(L10n.string("Mark"), items([
            .markIn, .markOut, .setRangeToClip, .clearRange,
        ]) + [nil] + items([
            .addMarker, .addAndEditMarker, .deleteMarker, .previousMarker, .nextMarker,
        ]) + [nil] + items([
            .playPause, .playReverse, .jogBackward, .stop, .jogForward, .playSelection,
        ]) + [nil] + items([
            .stepBackward, .stepForward, .jumpBackward10, .jumpForward10,
            .previousEdit, .nextEdit, .goToStart, .goToEnd,
        ]))
    }

    // MARK: - View menu

    private static func viewMenu() -> NSMenuItem {
        menu(L10n.string("View"), items([
            .zoomIn, .zoomOut, .zoomToFit,
        ]) + [nil] + items([
            .goToTimeline, .goToViewer,
        ]) + [nil] + [
            item(.toggleMediaPanel, action: #selector(EditorActions.toggleMediaPanel(_:))),
            item(.toggleInspector, action: #selector(EditorActions.toggleInspectorPanel(_:))),
            item(.toggleAgentPanel, action: #selector(EditorActions.toggleAgentPanel(_:))),
            nil,
            item(.maximizePanel, action: #selector(EditorActions.toggleMaximizePanel(_:))),
            nil,
            layoutSubmenuItem(),
            nil,
            item(.enterFullScreen, action: #selector(NSWindow.toggleFullScreen(_:))),
        ])
    }

    private static func layoutSubmenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L10n.string("Layout"), action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: L10n.string("Layout"))
        let defaultItem = Self.item(.defaultLayout, action: #selector(EditorActions.setLayoutDefault(_:)))
        defaultItem.title = L10n.string(key: LayoutPreset.default.label)
        submenu.addItem(defaultItem)
        submenu.addItem(NSMenuItem(title: L10n.string(key: LayoutPreset.media.label), action: #selector(EditorActions.setLayoutMedia(_:)), keyEquivalent: ""))
        submenu.addItem(NSMenuItem(title: L10n.string(key: LayoutPreset.vertical.label), action: #selector(EditorActions.setLayoutVertical(_:)), keyEquivalent: ""))
        item.submenu = submenu
        return item
    }

    // MARK: - Help menu

    private static func helpMenu() -> NSMenuItem {
        menu(L10n.string("Help"), [
            NSMenuItem(title: L10n.string("Tutorial"), action: #selector(AppDelegate.showTutorial(_:)), keyEquivalent: ""),
            nil,
            item(.keyboardShortcuts, action: #selector(AppDelegate.showKeyboardShortcuts(_:))),
            NSMenuItem(title: L10n.string("MCP Instructions"), action: #selector(AppDelegate.showMCPInstructions(_:)), keyEquivalent: ""),
            nil,
            NSMenuItem(title: L10n.string("Send Feedback…"), action: #selector(AppDelegate.showFeedback(_:)), keyEquivalent: ""),
        ])
    }
}

/// Actions dispatched through the responder chain to reach the active EditorViewModel.
@MainActor @objc protocol EditorActions {
    func performEditorCommand(_ sender: Any?)
    func selectForwardOnTrack(_ sender: Any?)
    func selectForwardOnAllTracks(_ sender: Any?)
    func toggleRippleTimelineMarkers(_ sender: Any?)
    func importMedia(_ sender: Any?)
    func newMediaFolder(_ sender: Any?)
    func showExport(_ sender: Any?)
    func toggleMediaPanel(_ sender: Any?)
    func toggleInspectorPanel(_ sender: Any?)
    func toggleAgentPanel(_ sender: Any?)
    func toggleMaximizePanel(_ sender: Any?)
    func setLayoutDefault(_ sender: Any?)
    func setLayoutMedia(_ sender: Any?)
    func setLayoutVertical(_ sender: Any?)
}
