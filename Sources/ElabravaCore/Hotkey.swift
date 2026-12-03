import Foundation

/// A global hotkey as the config writes it: modifiers, then one key, joined
/// with `+`, such as `ctrl+\``, `cmd+shift+t` or `alt+f12`. The modifiers
/// are `ctrl` (also `control`), `alt` (also `option` and `opt`), `shift` and
/// `cmd` (also `command`); the key is one of `Key`'s names, `return` or
/// `esc`, or one character of a US layout. Case is ignored.
///
/// A character key needs `ctrl`, `alt` or `cmd`, so the hotkey does not take
/// a letter away from every program; a named key (`f12`) may stand alone.
public struct Hotkey: Sendable, Equatable, CustomStringConvertible {
    /// The macOS virtual key code of the key (`kVK_…`).
    public var keyCode: UInt16
    /// Only `.control`, `.option`, `.shift` and `.command`.
    public var mods: KeyMods
    /// The key's name, lowercased, as the string had it.
    public var key: String

    /// Why a string is not a hotkey.
    public enum Problem: Error, Sendable, Equatable, CustomStringConvertible {
        case empty
        case noKey
        case unknownModifier(String)
        case repeatedModifier(String)
        case unknownKey(String)
        /// A character with no modifier, or with Shift only.
        case needsModifier(String)

        public var description: String {
            switch self {
            case .empty: "The hotkey is empty."
            case .noKey: "The hotkey has no key after its modifiers."
            case .unknownModifier(let name): "\"\(name)\" is not a modifier: ctrl, alt, option, shift, cmd."
            case .repeatedModifier(let name): "\"\(name)\" is given twice."
            case .unknownKey(let name): "\"\(name)\" is not a key name or a character of a US layout."
            case .needsModifier(let name): "\"\(name)\" needs ctrl, alt or cmd, else it takes the key from every program."
            }
        }
    }

    public init(_ text: String) throws(Problem) {
        let name = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !name.isEmpty else { throw .empty }
        var parts = name.split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let last = parts.popLast(), !last.isEmpty else { throw .noKey }
        var mods: KeyMods = []
        for part in parts {
            let mod: KeyMods
            switch part {
            case "ctrl", "control": mod = .control
            case "alt", "option", "opt": mod = .option
            case "shift": mod = .shift
            case "cmd", "command": mod = .command
            default: throw .unknownModifier(part)
            }
            guard !mods.contains(mod) else { throw .repeatedModifier(part) }
            mods.insert(mod)
        }
        switch last {
        case "return": keyCode = Key.enter.keyCode
        case "esc": keyCode = Key.escape.keyCode
        default:
            if let named = Key(rawValue: last) {
                keyCode = named.keyCode
            } else if last.count == 1, let character = last.first, let code = Key.characters[character] {
                guard !mods.intersection([.control, .option, .command]).isEmpty else { throw .needsModifier(last) }
                keyCode = code
            } else {
                throw .unknownKey(last)
            }
        }
        self.mods = mods
        key = last
    }

    /// The hotkey as the config writes it, the modifiers in a fixed order.
    public var description: String {
        let names: [(KeyMods, String)] = [(.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        return (names.filter { mods.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }
}
