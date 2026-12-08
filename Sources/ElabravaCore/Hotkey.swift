import Foundation

/// A global hotkey as the config writes it: modifiers, then one key, joined
/// with `+`, such as `ctrl+\``, `cmd+shift+t` or `alt+f12`. The modifiers
/// are `ctrl` (also `control`), `alt` (also `option` and `opt`), `shift` and
/// `cmd` (also `command`); the key is one of `Key`'s names, `return` or
/// `esc`, or one character of a US layout. Case is ignored.
///
/// Only a function key (`f1` to `f12`) may stand alone or take Shift only;
/// every other key needs `ctrl`, `alt` or `cmd`, so the hotkey does not take
/// a letter, Space, Return, Tab or an arrow away from every program.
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
        /// A key other than f1 to f12 with no modifier, or with Shift only.
        case needsModifier(String)

        public var description: String {
            switch self {
            case .empty: "The hotkey is empty."
            case .noKey: "The hotkey has no key after its modifiers."
            case .unknownModifier(let name): "\"\(name)\" is not a modifier: ctrl, alt, option, shift, cmd."
            case .repeatedModifier(let name): "\"\(name)\" is given twice."
            case .unknownKey(let name): "\"\(name)\" is not a key name or a character of a US layout."
            case .needsModifier(let name):
                "\"\(name)\" needs ctrl, alt or cmd, else it takes the key from every program; only f1 to f12 may stand alone."
            }
        }
    }

    /// `anyKey` lets any key stand alone, as a key binding of a terminal
    /// may (`KeyBindings`): it takes the key from that terminal only.
    public init(_ text: String, anyKey: Bool = false) throws(Problem) {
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
        let named: Key? =
            switch last {
            case "return": .enter
            case "esc": .escape
            default: Key(rawValue: last)
            }
        if let named {
            keyCode = named.keyCode
        } else if last.count == 1, let character = last.first, let code = Key.characters[character] {
            keyCode = code
        } else {
            throw .unknownKey(last)
        }
        guard anyKey || Self.standAlone.contains(last) || !mods.isDisjoint(with: [.control, .option, .command]) else {
            throw .needsModifier(last)
        }
        self.mods = mods
        key = last
    }

    /// The keys that no program needs bare: f1 to f12.
    static let standAlone = Set((1...12).map { "f\($0)" })

    /// The hotkey as the config writes it, the modifiers in a fixed order.
    public var description: String {
        let names: [(KeyMods, String)] = [(.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        return (names.filter { mods.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }
}
