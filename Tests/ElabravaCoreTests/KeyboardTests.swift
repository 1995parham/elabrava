import Foundation
import GhosttyVt
import Testing

@testable import ElabravaCore

@Suite struct KeyboardTests {
    /// Key codes from Carbon's Events.h, written out so the core needs no Carbon.
    let up: UInt16 = 0x7E
    let c: UInt16 = 0x08
    let b: UInt16 = 0x0B
    let f5: UInt16 = 0x60
    let escape: UInt16 = 0x35

    func encode(_ press: KeyPress, after output: String = "", optionAsAlt: OptionAsAlt = .left) -> String {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write(output)
        return String(decoding: terminal.encode(press, optionAsAlt: optionAsAlt), as: UTF8.self)
    }

    @Test func theUpArrowFollowsApplicationCursorMode() {
        let press = KeyPress(keyCode: up)
        #expect(encode(press) == "\u{1b}[A")
        // DECCKM, as vim and less set it.
        #expect(encode(press, after: "\u{1b}[?1h") == "\u{1b}OA")
        #expect(encode(press, after: "\u{1b}[?1h\u{1b}[?1l") == "\u{1b}[A")
    }

    @Test func controlAndALetterIsOneByte() {
        #expect(encode(KeyPress(keyCode: c, mods: .control, text: "c", unshifted: "c")) == "\u{03}")
        // A Persian input source gives "ز" for the key of C: the key's place counts.
        #expect(encode(KeyPress(keyCode: c, mods: .control, text: "ز", unshifted: "ز")) == "\u{03}")
        // ⌃[, ⌃I and ⌃M are ESC, Tab and Return without the kitty protocol.
        #expect(encode(KeyPress(keyCode: 0x21, mods: .control, text: "[", unshifted: "[")) == "\u{1b}")
        #expect(encode(KeyPress(keyCode: 0x22, mods: .control, text: "i", unshifted: "i")) == "\t")
        #expect(encode(KeyPress(keyCode: 0x2E, mods: .control, text: "m", unshifted: "m")) == "\r")
        #expect(
            encode(KeyPress(keyCode: 0x21, mods: .control, text: "[", unshifted: "["), after: "\u{1b}[>1u")
                == "\u{1b}[91;5u")
    }

    @Test func controlBracketIAndMFollowTheKeyWithAPersianInputSource() {
        // The Persian layout gives "ج", "ه" and "پ" on the keys of [, I and M.
        #expect(encode(KeyPress(keyCode: 0x21, mods: .control, text: "ج", unshifted: "ج")) == "\u{1b}")
        #expect(encode(KeyPress(keyCode: 0x22, mods: .control, text: "ه", unshifted: "ه")) == "\t")
        #expect(encode(KeyPress(keyCode: 0x2E, mods: .control, text: "پ", unshifted: "پ")) == "\r")
        // Caps Lock does not change them.
        #expect(encode(KeyPress(keyCode: 0x22, mods: [.control, .capsLock], text: "ه", unshifted: "ه")) == "\t")
        // With Shift or with the kitty protocol, the encoder's bytes stay.
        #expect(encode(KeyPress(keyCode: 0x22, mods: [.control, .shift], text: "I", unshifted: "i")) != "\t")
        #expect(
            encode(KeyPress(keyCode: 0x2E, mods: .control, text: "پ", unshifted: "پ"), after: "\u{1b}[>1u") != "\r")
        // modifyOtherKeys state 2 keeps its own form.
        #expect(
            encode(KeyPress(keyCode: 0x21, mods: .control, text: "[", unshifted: "["), after: "\u{1b}[>4;2m")
                == "\u{1b}[27;5;91~")
    }

    @Test func optionAsAltSendsEscape() {
        // Left Option as Alt: the app looks the key up without Option, so the text is "b".
        let left = KeyPress(keyCode: b, mods: .option, text: "b", unshifted: "b")
        #expect(encode(left) == "\u{1b}b")
        #expect(encode(left, optionAsAlt: .both) == "\u{1b}b")
        // The right Option types macOS's own character when only the left one is Alt.
        let right = KeyPress(
            keyCode: b, mods: [.option, .rightOption], consumedMods: [.option, .rightOption], text: "∫", unshifted: "b")
        #expect(encode(right) == "∫")
        #expect(encode(right, optionAsAlt: .none) == "∫")
    }

    @Test func shiftAndAFunctionKeyCarryTheModifier() {
        #expect(encode(KeyPress(keyCode: f5)) == "\u{1b}[15~")
        #expect(encode(KeyPress(keyCode: f5, mods: .shift)) == "\u{1b}[15;2~")
    }

    @Test func theKittyProtocolTellsKeysApart() {
        // CSI > 1 u: disambiguate escape codes.
        #expect(encode(KeyPress(keyCode: escape), after: "\u{1b}[>1u") == "\u{1b}[27u")
        #expect(
            encode(KeyPress(keyCode: c, mods: .control, text: "c", unshifted: "c"), after: "\u{1b}[>1u") == "\u{1b}[99;5u")
        // A plain letter is still the letter.
        #expect(encode(KeyPress(keyCode: c, text: "c", unshifted: "c"), after: "\u{1b}[>1u") == "c")
        // Without the protocol a release sends nothing.
        #expect(encode(KeyPress(keyCode: c, action: .release, text: "c", unshifted: "c")) == "")
    }

    @Test func modifyOtherKeysEncodesControlCharacters() {
        // CSI > 4 ; 2 m: xterm's modifyOtherKeys state 2.
        let press = KeyPress(keyCode: c, mods: .control, text: "c", unshifted: "c")
        #expect(encode(press, after: "\u{1b}[>4;2m") == "\u{1b}[27;5;99~")
    }

    @Test func theKeypadFollowsApplicationKeypadMode() {
        let enter = KeyPress(keyCode: 0x4C)
        #expect(encode(enter) == "\r")
        // DECKPAM (ESC =) counts once the program turns off mode 1035,
        // which, as in xterm, keeps the keypad numeric while it is on.
        #expect(encode(enter, after: "\u{1b}=") == "\r")
        #expect(encode(enter, after: "\u{1b}[?1035l\u{1b}=") == "\u{1b}OM")
    }

    @Test func navigationKeysCarryModifiers() {
        #expect(encode(KeyPress(keyCode: 0x73)) == "\u{1b}[H")
        #expect(encode(KeyPress(keyCode: 0x73, mods: .shift)) == "\u{1b}[1;2H")
        #expect(encode(KeyPress(keyCode: 0x75, mods: .control)) == "\u{1b}[3;5~")
        #expect(encode(KeyPress(keyCode: 0x72)) == "\u{1b}[2~")
        #expect(encode(KeyPress(keyCode: 0x74, mods: .option), optionAsAlt: .left) == "\u{1b}[5;3~")
        #expect(encode(KeyPress(keyCode: 0x7A)) == "\u{1b}OP")
    }

    @Test func aComposingKeySendsNothing() {
        #expect(encode(KeyPress(keyCode: 0x0E, mods: .option, text: "´", composing: true), optionAsAlt: .none) == "")
    }

    @Test func controlTextIsLeftOut() {
        #expect(KeyPress.typed("\u{03}") == "")
        #expect(KeyPress.typed("\u{F704}") == "")
        #expect(KeyPress.typed("سلام") == "سلام")
    }

    @Test func focusReportsNeedMode1004() {
        let terminal = Terminal(columns: 20, rows: 3)
        #expect(terminal.focusReport(gained: true) == nil)
        terminal.write("\u{1b}[?1004h")
        #expect(terminal.focusReport(gained: true) == Data("\u{1b}[I".utf8))
        #expect(terminal.focusReport(gained: false) == Data("\u{1b}[O".utf8))
    }

    @Test func theMacKeyCodesMapToTheLibrarysKeys() {
        #expect(MacKeyCode.key(0x00) == GHOSTTY_KEY_A)
        #expect(MacKeyCode.key(0x08) == GHOSTTY_KEY_C)
        #expect(MacKeyCode.key(0x24) == GHOSTTY_KEY_ENTER)
        #expect(MacKeyCode.key(0x4C) == GHOSTTY_KEY_NUMPAD_ENTER)
        #expect(MacKeyCode.key(0x7A) == GHOSTTY_KEY_F1)
        #expect(MacKeyCode.key(0x6F) == GHOSTTY_KEY_F12)
        #expect(MacKeyCode.key(0x72) == GHOSTTY_KEY_INSERT)
        #expect(MacKeyCode.key(0x75) == GHOSTTY_KEY_DELETE)
        #expect(MacKeyCode.key(0x33) == GHOSTTY_KEY_BACKSPACE)
        #expect(MacKeyCode.key(0x7E) == GHOSTTY_KEY_ARROW_UP)
        #expect(MacKeyCode.key(0xFF) == GHOSTTY_KEY_UNIDENTIFIED)
        // Each of the 26 letters, the 10 digits and the F keys has one code.
        let values = Set(MacKeyCode.keys.values.map(\.rawValue))
        #expect(values.count == MacKeyCode.keys.count)
        for key in GHOSTTY_KEY_A.rawValue...GHOSTTY_KEY_Z.rawValue { #expect(values.contains(key)) }
        for key in GHOSTTY_KEY_F1.rawValue...GHOSTTY_KEY_F20.rawValue { #expect(values.contains(key)) }
    }

    @Test func theFlagsTellLeftFromRight() {
        // NSEvent.ModifierFlags.option with NX_DEVICELALTKEYMASK, then NX_DEVICERALTKEYMASK.
        #expect(KeyMods(macFlags: 1 << 19 | 0x20) == .option)
        #expect(KeyMods(macFlags: 1 << 19 | 0x40) == [.option, .rightOption])
        #expect(KeyMods(macFlags: 1 << 18 | 1 << 17 | 0x2000 | 0x2) == [.control, .rightControl, .shift])
        #expect(KeyMods(macFlags: 1 << 16) == .capsLock)
        #expect(OptionAsAlt.left.applies(to: .option))
        #expect(!OptionAsAlt.left.applies(to: [.option, .rightOption]))
        #expect(OptionAsAlt.right.applies(to: [.option, .rightOption]))
        #expect(!OptionAsAlt.none.applies(to: .option))
        #expect(!OptionAsAlt.both.applies(to: .control))
        #expect(MacKeyCode.modifierIsDown(0x3D, macFlags: 1 << 19 | 0x40) == true)
        #expect(MacKeyCode.modifierIsDown(0x3A, macFlags: 1 << 19 | 0x40) == false)
        #expect(MacKeyCode.modifierIsDown(0x00, macFlags: 0) == nil)
    }
}
