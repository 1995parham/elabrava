import Foundation
import GhosttyVt

extension Terminal {
    /// The bytes a key sends to the program, by the modes it set now.
    public func encode(_ press: KeyPress, optionAsAlt: OptionAsAlt) -> Data {
        let bytes = keys.encode(press, terminal: terminal, optionAsAlt: optionAsAlt)
        // The encoder follows fixterms and sends ⌃[, ⌃I and ⌃M as CSI u even
        // without the kitty protocol, which a shell does not read. Without
        // the protocol they are ESC, Tab and Return, as in xterm. The key
        // decides, not the text: a Persian input source gives "ج" for ⌃[.
        if kittyFlags == 0, press.action != .release,
            press.mods.intersection([.shift, .control, .option, .command]) == .control,
            let legacy = Self.fixterms[press.keyCode], bytes.starts(with: [0x1b, 0x5b]), bytes.last == UInt8(ascii: "u")
        {
            return legacy
        }
        return bytes
    }

    /// The legacy bytes of ⌃[, ⌃I and ⌃M, by the macOS key code.
    private static let fixterms: [UInt16: Data] = [0x21: Data([0x1b]), 0x22: Data([0x09]), 0x2E: Data([0x0d])]

    /// The kitty keyboard protocol's flags the program set (`CSI > n u`).
    var kittyFlags: UInt8 {
        var flags: UInt8 = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, &flags)
        return flags
    }

    /// The bytes that tell the program the window gained or lost the focus
    /// (CSI I, CSI O; focus.h), or nil when it did not ask for them with
    /// mode 1004.
    public func focusReport(gained: Bool) -> Data? {
        guard mode(1004) else { return nil }
        var buffer = [UInt8](repeating: 0, count: 8)
        var written = 0
        let event = gained ? GHOSTTY_FOCUS_GAINED : GHOSTTY_FOCUS_LOST
        guard ghostty_focus_encode(event, &buffer, buffer.count, &written) == GHOSTTY_SUCCESS else { return nil }
        return Data(buffer.prefix(written))
    }

    /// Whether a DEC private mode is set (`CSI ? n h`).
    func mode(_ number: UInt16) -> Bool {
        var query = GhosttyTerminalModeConfig(mode: ghostty_mode_new(number, false), value: false)
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &query) == GHOSTTY_SUCCESS else { return false }
        return query.value
    }
}
