import Foundation

/// The keys an agent presses by name with the control socket's `keys`
/// method. A name becomes a key event on the key's place on the keyboard,
/// and the terminal's key encoder turns it into bytes, as for the keyboard:
/// so `up` sends `ESC O A` when vim asked for application cursor keys.
public enum Key: String, CaseIterable, Sendable {
    case enter
    case tab
    case escape
    case backspace
    case insert
    case delete
    case up
    case down
    case left
    case right
    case home
    case end
    case pageUp = "pageup"
    case pageDown = "pagedown"
    case space
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12

    /// The macOS virtual key code of the key (`kVK_…`).
    var keyCode: UInt16 {
        switch self {
        case .enter: 0x24
        case .tab: 0x30
        case .escape: 0x35
        case .backspace: 0x33
        case .insert: 0x72
        case .delete: 0x75
        case .up: 0x7E
        case .down: 0x7D
        case .left: 0x7B
        case .right: 0x7C
        case .home: 0x73
        case .end: 0x77
        case .pageUp: 0x74
        case .pageDown: 0x79
        case .space: 0x31
        case .f1: 0x7A
        case .f2: 0x78
        case .f3: 0x63
        case .f4: 0x76
        case .f5: 0x60
        case .f6: 0x61
        case .f7: 0x62
        case .f8: 0x64
        case .f9: 0x65
        case .f10: 0x6D
        case .f11: 0x67
        case .f12: 0x6F
        }
    }

    /// The character keys of a US layout and their key codes, for a name
    /// such as `ctrl+c` or `alt+.`.
    static let characters: [Character: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09,
        "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14,
        "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18, "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E,
        "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
        "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
    ]
}

/// A key with its modifiers, as the control socket names it: `enter`,
/// `shift+f5`, `ctrl+c`, `alt+b`, `ctrl+alt+x`. The modifiers are `ctrl`,
/// `alt` (also `opt` and `meta`), `shift` and `cmd`; the key is one of
/// `Key`'s names, `return` or `esc`, or one character of a US layout. Case
/// is ignored.
public struct KeyChord: Sendable, Equatable {
    public var keyCode: UInt16
    public var mods: KeyMods
    /// The character the key types; empty for a key that types none.
    public var text: String

    public init?(named name: String) {
        var parts = name.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        var mods: KeyMods = []
        for part in parts {
            switch part {
            case "ctrl": mods.insert(.control)
            case "alt", "opt", "meta": mods.insert(.option)
            case "shift": mods.insert(.shift)
            case "cmd": mods.insert(.command)
            default: return nil
            }
        }
        self.mods = mods
        switch last {
        case "return": (keyCode, text) = (Key.enter.keyCode, "")
        case "esc": (keyCode, text) = (Key.escape.keyCode, "")
        default:
            if let key = Key(rawValue: last) {
                (keyCode, text) = (key.keyCode, key == .space ? " " : "")
            } else if last.count == 1, let character = last.first, let code = Key.characters[character] {
                keyCode = code
                text = mods.contains(.shift) && character.isLetter ? character.uppercased() : String(character)
            } else {
                return nil
            }
        }
    }

    /// The key going down and then up. Alt is Meta here: the name asks for
    /// Alt, not for a macOS Option character.
    public var presses: [KeyPress] {
        let unshifted = text.lowercased().unicodeScalars.first
        let consumed: KeyMods = text != text.lowercased() ? .shift : []
        return [KeyPress.Action.press, .release].map {
            KeyPress(keyCode: keyCode, action: $0, mods: mods, consumedMods: consumed, text: text, unshifted: unshifted)
        }
    }

    /// The bytes the chord sends to a program in `terminal`.
    public func bytes(in terminal: Terminal) -> Data {
        presses.reduce(into: Data()) { $0.append(terminal.encode($1, optionAsAlt: .both)) }
    }
}
