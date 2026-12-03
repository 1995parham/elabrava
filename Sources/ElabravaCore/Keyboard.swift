import GhosttyVt

/// The modifiers of a key event, with the bits of libghostty-vt's
/// `GhosttyMods` (key/event.h): a side bit says that the right key of that
/// pair is down.
public struct KeyMods: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let shift = KeyMods(rawValue: 1 << 0)
    public static let control = KeyMods(rawValue: 1 << 1)
    /// Option, which a terminal calls Alt or Meta.
    public static let option = KeyMods(rawValue: 1 << 2)
    /// Command, which a terminal calls Super.
    public static let command = KeyMods(rawValue: 1 << 3)
    public static let capsLock = KeyMods(rawValue: 1 << 4)
    public static let numLock = KeyMods(rawValue: 1 << 5)
    public static let rightShift = KeyMods(rawValue: 1 << 6)
    public static let rightControl = KeyMods(rawValue: 1 << 7)
    public static let rightOption = KeyMods(rawValue: 1 << 8)
    public static let rightCommand = KeyMods(rawValue: 1 << 9)

    /// The modifiers of an `NSEvent.modifierFlags` raw value. Its low bits
    /// (`NX_DEVICE…KEYMASK`) tell the left key from the right one; when
    /// both keys are down the left one counts.
    public init(macFlags flags: UInt) {
        var mods: KeyMods = []
        // The device-independent bits and the side bits of IOLLEvent.h:
        // (flag, mods, left key, right key).
        let pairs: [(UInt, KeyMods, UInt, UInt)] = [
            (1 << 17, .shift, 0x0002, 0x0004),
            (1 << 18, .control, 0x0001, 0x2000),
            (1 << 19, .option, 0x0020, 0x0040),
            (1 << 20, .command, 0x0008, 0x0010),
        ]
        for (flag, mod, left, right) in pairs where flags & flag != 0 {
            mods.insert(mod)
            if flags & right != 0, flags & left == 0 { mods.insert(KeyMods(rawValue: mod.rawValue << 6)) }
        }
        if flags & (1 << 16) != 0 { mods.insert(.capsLock) }
        self = mods
    }
}

/// Which Option key types as Alt (Meta), so Option-B sends ESC b, as the
/// config's `[keyboard] option_as_alt` says. The other Option key keeps
/// macOS's own characters, such as the Persian layout's.
public enum OptionAsAlt: String, Sendable, CaseIterable {
    case left
    case right
    case both
    case none

    /// Whether the Option key in `mods` is Alt: then the app looks up the
    /// key's characters without Option.
    public func applies(to mods: KeyMods) -> Bool {
        guard mods.contains(.option) else { return false }
        switch self {
        case .left: return !mods.contains(.rightOption)
        case .right: return mods.contains(.rightOption)
        case .both: return true
        case .none: return false
        }
    }

    var ghostty: GhosttyOptionAsAlt {
        switch self {
        case .left: GHOSTTY_OPTION_AS_ALT_LEFT
        case .right: GHOSTTY_OPTION_AS_ALT_RIGHT
        case .both: GHOSTTY_OPTION_AS_ALT_TRUE
        case .none: GHOSTTY_OPTION_AS_ALT_FALSE
        }
    }
}

/// One key event as the key encoder takes it: the physical key by its macOS
/// virtual key code (`kVK_…`), the modifiers, and the text the keyboard
/// layout gives for it.
public struct KeyPress: Sendable, Equatable {
    public enum Action: Sendable {
        case press
        case `repeat`
        case release
    }

    public var keyCode: UInt16
    public var action: Action
    public var mods: KeyMods
    /// The modifiers the layout used to make `text` (Shift for "A", Option
    /// for "∫"); the encoder does not send them again.
    public var consumedMods: KeyMods
    /// The text the key types, without Control; control characters and
    /// the private-use characters of function keys are left out.
    public var text: String
    /// The character of the key with no modifiers, for the kitty protocol.
    public var unshifted: Unicode.Scalar?
    /// The key is part of a composition (a dead key, an input method), so it
    /// sends nothing.
    public var composing: Bool

    public init(
        keyCode: UInt16, action: Action = .press, mods: KeyMods = [], consumedMods: KeyMods = [], text: String = "",
        unshifted: Unicode.Scalar? = nil, composing: Bool = false
    ) {
        self.keyCode = keyCode
        self.action = action
        self.mods = mods
        self.consumedMods = consumedMods
        self.text = Self.typed(text)
        self.unshifted = unshifted
        self.composing = composing
    }

    /// The text without what the encoder must not get (key/event.h): a C0
    /// control character, DEL, or a macOS function-key character
    /// (U+F700–U+F8FF). Those keys go by their key code.
    public static func typed(_ text: String) -> String {
        let scalars = text.unicodeScalars
        if scalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f || (0xF700...0xF8FF).contains($0.value) }) {
            return ""
        }
        return text
    }
}

/// The macOS virtual key codes (`kVK_…` in Carbon's Events.h), which name a
/// key by its place on the keyboard, mapped to libghostty-vt's `GhosttyKey`
/// (W3C key codes). The place, not the layout: ⌃C is Control and the key
/// of C on a Latin keyboard, also with a Persian input source. The table is
/// the one of Ghostty's `src/input/keycodes.zig`.
public enum MacKeyCode {
    static let keys: [UInt16: GhosttyKey] = [
        0x00: GHOSTTY_KEY_A, 0x01: GHOSTTY_KEY_S, 0x02: GHOSTTY_KEY_D, 0x03: GHOSTTY_KEY_F, 0x04: GHOSTTY_KEY_H,
        0x05: GHOSTTY_KEY_G, 0x06: GHOSTTY_KEY_Z, 0x07: GHOSTTY_KEY_X, 0x08: GHOSTTY_KEY_C, 0x09: GHOSTTY_KEY_V,
        0x0A: GHOSTTY_KEY_INTL_BACKSLASH, 0x0B: GHOSTTY_KEY_B, 0x0C: GHOSTTY_KEY_Q, 0x0D: GHOSTTY_KEY_W,
        0x0E: GHOSTTY_KEY_E, 0x0F: GHOSTTY_KEY_R, 0x10: GHOSTTY_KEY_Y, 0x11: GHOSTTY_KEY_T, 0x12: GHOSTTY_KEY_DIGIT_1,
        0x13: GHOSTTY_KEY_DIGIT_2, 0x14: GHOSTTY_KEY_DIGIT_3, 0x15: GHOSTTY_KEY_DIGIT_4, 0x16: GHOSTTY_KEY_DIGIT_6,
        0x17: GHOSTTY_KEY_DIGIT_5, 0x18: GHOSTTY_KEY_EQUAL, 0x19: GHOSTTY_KEY_DIGIT_9, 0x1A: GHOSTTY_KEY_DIGIT_7,
        0x1B: GHOSTTY_KEY_MINUS, 0x1C: GHOSTTY_KEY_DIGIT_8, 0x1D: GHOSTTY_KEY_DIGIT_0, 0x1E: GHOSTTY_KEY_BRACKET_RIGHT,
        0x1F: GHOSTTY_KEY_O, 0x20: GHOSTTY_KEY_U, 0x21: GHOSTTY_KEY_BRACKET_LEFT, 0x22: GHOSTTY_KEY_I,
        0x23: GHOSTTY_KEY_P, 0x24: GHOSTTY_KEY_ENTER, 0x25: GHOSTTY_KEY_L, 0x26: GHOSTTY_KEY_J, 0x27: GHOSTTY_KEY_QUOTE,
        0x28: GHOSTTY_KEY_K, 0x29: GHOSTTY_KEY_SEMICOLON, 0x2A: GHOSTTY_KEY_BACKSLASH, 0x2B: GHOSTTY_KEY_COMMA,
        0x2C: GHOSTTY_KEY_SLASH, 0x2D: GHOSTTY_KEY_N, 0x2E: GHOSTTY_KEY_M, 0x2F: GHOSTTY_KEY_PERIOD,
        0x30: GHOSTTY_KEY_TAB, 0x31: GHOSTTY_KEY_SPACE, 0x32: GHOSTTY_KEY_BACKQUOTE, 0x33: GHOSTTY_KEY_BACKSPACE,
        0x35: GHOSTTY_KEY_ESCAPE, 0x36: GHOSTTY_KEY_META_RIGHT, 0x37: GHOSTTY_KEY_META_LEFT,
        0x38: GHOSTTY_KEY_SHIFT_LEFT, 0x39: GHOSTTY_KEY_CAPS_LOCK, 0x3A: GHOSTTY_KEY_ALT_LEFT,
        0x3B: GHOSTTY_KEY_CONTROL_LEFT, 0x3C: GHOSTTY_KEY_SHIFT_RIGHT, 0x3D: GHOSTTY_KEY_ALT_RIGHT,
        0x3E: GHOSTTY_KEY_CONTROL_RIGHT, 0x3F: GHOSTTY_KEY_FN, 0x40: GHOSTTY_KEY_F17,
        0x41: GHOSTTY_KEY_NUMPAD_DECIMAL, 0x43: GHOSTTY_KEY_NUMPAD_MULTIPLY, 0x45: GHOSTTY_KEY_NUMPAD_ADD,
        0x47: GHOSTTY_KEY_NUM_LOCK, 0x48: GHOSTTY_KEY_AUDIO_VOLUME_UP, 0x49: GHOSTTY_KEY_AUDIO_VOLUME_DOWN,
        0x4A: GHOSTTY_KEY_AUDIO_VOLUME_MUTE, 0x4B: GHOSTTY_KEY_NUMPAD_DIVIDE, 0x4C: GHOSTTY_KEY_NUMPAD_ENTER,
        0x4E: GHOSTTY_KEY_NUMPAD_SUBTRACT, 0x4F: GHOSTTY_KEY_F18, 0x50: GHOSTTY_KEY_F19, 0x51: GHOSTTY_KEY_NUMPAD_EQUAL,
        0x52: GHOSTTY_KEY_NUMPAD_0, 0x53: GHOSTTY_KEY_NUMPAD_1, 0x54: GHOSTTY_KEY_NUMPAD_2, 0x55: GHOSTTY_KEY_NUMPAD_3,
        0x56: GHOSTTY_KEY_NUMPAD_4, 0x57: GHOSTTY_KEY_NUMPAD_5, 0x58: GHOSTTY_KEY_NUMPAD_6, 0x59: GHOSTTY_KEY_NUMPAD_7,
        0x5A: GHOSTTY_KEY_F20, 0x5B: GHOSTTY_KEY_NUMPAD_8, 0x5C: GHOSTTY_KEY_NUMPAD_9, 0x5D: GHOSTTY_KEY_INTL_YEN,
        0x5E: GHOSTTY_KEY_INTL_RO, 0x5F: GHOSTTY_KEY_NUMPAD_COMMA, 0x60: GHOSTTY_KEY_F5, 0x61: GHOSTTY_KEY_F6,
        0x62: GHOSTTY_KEY_F7, 0x63: GHOSTTY_KEY_F3, 0x64: GHOSTTY_KEY_F8, 0x65: GHOSTTY_KEY_F9, 0x67: GHOSTTY_KEY_F11,
        0x69: GHOSTTY_KEY_F13, 0x6A: GHOSTTY_KEY_F16, 0x6B: GHOSTTY_KEY_F14, 0x6D: GHOSTTY_KEY_F10,
        0x6E: GHOSTTY_KEY_CONTEXT_MENU, 0x6F: GHOSTTY_KEY_F12, 0x71: GHOSTTY_KEY_F15, 0x72: GHOSTTY_KEY_INSERT,
        0x73: GHOSTTY_KEY_HOME, 0x74: GHOSTTY_KEY_PAGE_UP, 0x75: GHOSTTY_KEY_DELETE, 0x76: GHOSTTY_KEY_F4,
        0x77: GHOSTTY_KEY_END, 0x78: GHOSTTY_KEY_F2, 0x79: GHOSTTY_KEY_PAGE_DOWN, 0x7A: GHOSTTY_KEY_F1,
        0x7B: GHOSTTY_KEY_ARROW_LEFT, 0x7C: GHOSTTY_KEY_ARROW_RIGHT, 0x7D: GHOSTTY_KEY_ARROW_DOWN,
        0x7E: GHOSTTY_KEY_ARROW_UP,
    ]

    /// The key, or `GHOSTTY_KEY_UNIDENTIFIED` for a code the table lacks;
    /// the encoder then sends the key's text.
    static func key(_ code: UInt16) -> GhosttyKey { keys[code] ?? GHOSTTY_KEY_UNIDENTIFIED }

    /// For a modifier key (Shift, Control, Option, Command, Caps Lock),
    /// whether `flagsChanged` saw it go down (true) or up (false), from the
    /// side bits of the event's raw flags; nil for any other key.
    public static func modifierIsDown(_ code: UInt16, macFlags flags: UInt) -> Bool? {
        let bits: [UInt16: UInt] = [
            0x36: 0x0010, 0x37: 0x0008, 0x38: 0x0002, 0x39: 1 << 16, 0x3A: 0x0020, 0x3B: 0x0001, 0x3C: 0x0004,
            0x3D: 0x0040, 0x3E: 0x2000,
        ]
        return bits[code].map { flags & $0 != 0 }
    }
}
