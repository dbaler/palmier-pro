import AppKit

/// A key plus modifiers, matched by physical key so Shift never changes which key it is.
struct KeyChord: Hashable, Sendable {
    enum Key: Hashable, Sendable {
        case character(Character)
        case space, delete, forwardDelete, left, right, up, down, home, end
    }

    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let control = Modifiers(rawValue: 1 << 2)
        static let shift = Modifiers(rawValue: 1 << 3)
    }

    let key: Key
    let modifiers: Modifiers

    init(_ key: Key, _ modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    static func char(_ c: Character, _ modifiers: Modifiers = []) -> KeyChord {
        KeyChord(.character(c), modifiers)
    }

    init?(event: NSEvent) {
        guard let key = Self.keysByCode[event.keyCode] else { return nil }
        let flags = event.modifierFlags
        var mods: Modifiers = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.shift) { mods.insert(.shift) }
        self.init(key, mods)
    }

    var menuKeyEquivalent: String {
        switch key {
        case .character(let c):
            if modifiers.contains(.shift), let shifted = Self.shiftedPunctuation[c] { String(shifted) } else { String(c) }
        case .space: " "
        case .delete: "\u{8}"
        case .forwardDelete: String(UnicodeScalar(NSDeleteFunctionKey)!)
        case .left: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case .right: String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .home: String(UnicodeScalar(NSHomeFunctionKey)!)
        case .end: String(UnicodeScalar(NSEndFunctionKey)!)
        }
    }

    var menuModifierMask: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        // AppKit matches shifted punctuation by the character it types.
        if case .character(let c) = key, Self.shiftedPunctuation[c] != nil { flags.remove(.shift) }
        return flags
    }

    private static let shiftedPunctuation: [Character: Character] = [
        "/": "?", ",": "<", ".": ">", "=": "+", "-": "_", ";": ":", "'": "\"", "[": "{", "]": "}",
        "\\": "|", "`": "~",
    ]

    /// Mac menu notation, e.g. ⇧⌘B.
    var displayString: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case .character(let c): s += String(c).uppercased()
        case .space: s += "Space"
        case .delete: s += "⌫"
        case .forwardDelete: s += "⌦"
        case .left: s += "←"
        case .right: s += "→"
        case .up: s += "↑"
        case .down: s += "↓"
        case .home: s += "Home"
        case .end: s += "End"
        }
        return s
    }

    /// ANSI key codes; the menu shows the same characters.
    static let keysByCode: [UInt16: Key] = {
        var map: [UInt16: Key] = [
            49: .space, 51: .delete, 117: .forwardDelete,
            123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end,
        ]
        let characters: [UInt16: Character] = [
            0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
            11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 18: "1", 19: "2",
            20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
            29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j",
            39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".",
            50: "`",
        ]
        for (code, c) in characters { map[code] = .character(c) }
        return map
    }()
}
