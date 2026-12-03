/// The keys that send an escape sequence or a control byte, by name. The
/// window's keyboard and the control socket's `keys` method both use this
/// table, so a named key sends what the key on the keyboard sends. The
/// libghostty-vt key encoder replaces it when the modes and the kitty
/// keyboard protocol come.
public enum Key: String, CaseIterable, Sendable {
    case enter
    case tab
    case escape
    case backspace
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

    /// The bytes the key sends, as text.
    public var sequence: String {
        switch self {
        case .enter: "\r"
        case .tab: "\t"
        case .escape: "\u{1b}"
        case .backspace: "\u{7f}"
        case .delete: "\u{1b}[3~"
        case .up: "\u{1b}[A"
        case .down: "\u{1b}[B"
        case .left: "\u{1b}[D"
        case .right: "\u{1b}[C"
        case .home: "\u{1b}[H"
        case .end: "\u{1b}[F"
        case .pageUp: "\u{1b}[5~"
        case .pageDown: "\u{1b}[6~"
        case .space: " "
        }
    }

    /// Control and a character: a letter, `[`, `\` or `]`, as one control
    /// byte (⌃C is 0x03); nil for any other character.
    public static func control(_ character: Character) -> String? {
        guard let ascii = character.lowercased().first?.asciiValue,
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(ascii) || "[\\]".utf8.contains(ascii)
        else { return nil }
        return String(UnicodeScalar(ascii & 0x1f))
    }

    /// A key by the name the control socket takes: one of the cases
    /// (`enter`, `up`, `pageup`, …), `return` and `esc` as other names, or
    /// `ctrl+` and a character (`ctrl+c`). Case is ignored; nil for an
    /// unknown name.
    public static func bytes(named name: String) -> String? {
        let name = name.lowercased()
        if name.hasPrefix("ctrl+"), name.count == 6, let character = name.last {
            return control(character)
        }
        switch name {
        case "return": return Key.enter.sequence
        case "esc": return Key.escape.sequence
        default: return Key(rawValue: name)?.sequence
        }
    }
}
