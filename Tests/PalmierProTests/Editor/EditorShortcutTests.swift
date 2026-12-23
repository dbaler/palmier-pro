import AppKit
import Testing
@testable import PalmierPro

@Suite("Editor shortcuts")
@MainActor
struct EditorShortcutTests {

    nonisolated static let finalCutKeys: [(KeyChord, EditorCommand)] = [
        (.char("a"), .selectTool), (.char("t"), .trimTool), (.char("p"), .positionTool), (.char("b"), .bladeTool),
        (.char("r"), .rangeTool), (.char("z"), .zoomTool), (.char("h"), .handTool),
        (.char("b", .command), .bladeAtPlayhead), (.char("b", [.command, .shift]), .bladeAll),
        (.char("e"), .appendToStoryline), (.char("w"), .insertAtPlayhead), (.char("q"), .connectToStoryline),
        (.char("d"), .overwriteAtPlayhead),
        (.char("[", .option), .trimStartToPlayhead), (.char("]", .option), .trimEndToPlayhead),
        (.char("\\", .option), .trimToRange),
        (.char("["), .selectLeftEdge), (.char("]"), .selectRightEdge), (.char("\\"), .selectBothEdges),
        (.char(","), .nudgeLeft), (.char("."), .nudgeRight),
        (.char(",", .shift), .nudgeLeftMany), (.char(".", .shift), .nudgeRightMany),
        (.char("x", .shift), .extendEditToPlayhead), (.char("d", .control), .changeDuration),
        (KeyChord(.delete), .rippleDelete), (KeyChord(.delete, .shift), .replaceWithGap),
        (.char("v"), .enableDisableClip), (.char("n"), .toggleSnapping), (.char("c"), .selectClipAtPlayhead),
        (.char("x"), .setRangeToClip), (.char("i"), .markIn), (.char("o"), .markOut),
        (.char("x", .option), .clearRange), (.char("a", [.command, .shift]), .deselectAll),
        (.char("d", .command), .duplicate), (.char("v", .option), .pasteAsConnected),
        (KeyChord(.right, .command), .selectNextItem), (KeyChord(.left, .command), .selectPreviousItem),
        (KeyChord(.space), .playPause), (.char("j"), .jogBackward), (.char("k"), .stop), (.char("l"), .jogForward),
        (.char("/"), .playSelection),
        (KeyChord(.left, .shift), .jumpBackward10), (KeyChord(.right, .shift), .jumpForward10),
        (KeyChord(.up), .previousEdit), (KeyChord(.down), .nextEdit), (.char(";"), .previousEdit), (.char("'"), .nextEdit),
        (KeyChord(.home), .goToStart), (KeyChord(.end), .goToEnd),
        (.char(";", .control), .previousMarker), (.char("'", .control), .nextMarker),
        (.char("m"), .addMarker), (.char("m", .option), .addAndEditMarker), (.char("m", .control), .deleteMarker),
        (.char("z", .shift), .zoomToFit), (.char("=", .command), .zoomIn), (.char("-", .command), .zoomOut),
        (.char("g", .option), .createCompoundClip), (.char("i", .command), .importMedia), (.char("e", .command), .export),
    ]

    @Test(arguments: finalCutKeys.indices)
    func keyRunsFinalCutCommand(index: Int) {
        let (chord, command) = Self.finalCutKeys[index]
        #expect(EditorCommand.command(for: chord) == command)
    }

    @Test func noChordBelongsToTwoCommands() {
        let chords = EditorCommand.allCases.flatMap(\.chords)
        #expect(chords.count == Set(chords).count)
    }

    @Test(arguments: [KeyChord.char("k", .command), .char("`"), .char("t", .command), .char("a", .shift)])
    func finalCutKeysWithNoEquivalentDoNothing(chord: KeyChord) {
        #expect(EditorCommand.command(for: chord) == nil)
    }

    @Test func eventMapsByPhysicalKeyAndModifiers() throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
            windowNumber: 0, context: nil, characters: "B", charactersIgnoringModifiers: "b",
            isARepeat: false, keyCode: 11
        ))
        #expect(KeyChord(event: event) == .char("b", [.command, .shift]))
    }

    @Test func shiftedPunctuationUsesTheTypedCharacterInMenus() {
        let chord = KeyChord.char("/", [.command, .shift])
        #expect(chord.menuKeyEquivalent == "?")
        #expect(chord.menuModifierMask == [.command])
    }

    @Test func keysAreInertWhileTyping() throws {
        let (controller, editor, window) = makeController()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(textView)
        #expect(window.makeFirstResponder(textView))

        #expect(controller.handleKeyDown(try keyEvent("b", keyCode: 11)) == false)
        #expect(editor.toolMode == .select)
    }

    @Test func keyChangesToolWhenNotTyping() throws {
        let (controller, editor, _) = makeController()
        #expect(controller.handleKeyDown(try keyEvent("b", keyCode: 11)))
        #expect(editor.toolMode == .blade)
        #expect(controller.handleKeyDown(try keyEvent("p", keyCode: 35)))
        #expect(editor.toolMode == .position)
        #expect(controller.handleKeyDown(try keyEvent("r", keyCode: 15)))
        #expect(editor.toolMode == .range)
        #expect(controller.handleKeyDown(try keyEvent("z", keyCode: 6)))
        #expect(editor.toolMode == .zoom)
        #expect(controller.handleKeyDown(try keyEvent("h", keyCode: 4)))
        #expect(editor.toolMode == .hand)
    }

    @Test func helpListsEveryKeyedCommand() {
        let keyed = EditorCommand.allCases.filter { !$0.chords.isEmpty }
        #expect(keyed.allSatisfy { !$0.tooltip.isEmpty && $0.tooltip.contains($0.primaryChord!.displayString) })
    }

    private func makeController() -> (EditorWindowController, EditorViewModel, NSWindow) {
        let editor = EditorViewModel()
        editor.timeline = Fixtures.timeline(tracks: [Fixtures.videoTrack()])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        return (EditorWindowController(editorViewModel: editor, window: window), editor, window)
    }

    private func keyEvent(_ characters: String, keyCode: UInt16) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
    }
}
