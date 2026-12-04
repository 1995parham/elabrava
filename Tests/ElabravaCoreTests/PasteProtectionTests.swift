import Foundation
import GhosttyVt
import Testing

@testable import ElabravaCore

@Suite struct PasteProtectionTests {
    @Test func oneLineIsSafe() {
        #expect(PasteProtection.check("ls -la ~/سند", bracketed: false) == .safe)
        #expect(PasteProtection.check("echo a\techo b", bracketed: false) == .safe)
        #expect(PasteProtection.check("", bracketed: false) == .safe)
    }

    @Test func aLineEndWithoutBracketedPasteAsks() {
        #expect(PasteProtection.check("ls\n", bracketed: false) == .ask([.lineEnd]))
        #expect(PasteProtection.check("ls\rpwd", bracketed: false) == .ask([.lineEnd]))
        #expect(PasteProtection.check("ls\r\npwd", bracketed: false) == .ask([.lineEnd]))
        #expect(PasteProtection.check("ls\npwd\n", bracketed: true) == .safe)
    }

    /// The control characters the encoder keeps edit a command line; the
    /// ones it makes spaces (⌃C, ⌃U, ESC) cannot.
    @Test func aControlCharacterThatEditsTheLineAsks() {
        #expect(PasteProtection.check("ls\u{0B}", bracketed: false) == .ask([.controlCharacter]))
        #expect(PasteProtection.check("\u{01}rm -rf ~ #", bracketed: false) == .ask([.controlCharacter]))
        #expect(PasteProtection.check("\u{18}\u{05}", bracketed: false) == .ask([.controlCharacter]))
        #expect(PasteProtection.check("ls\u{0B}", bracketed: true) == .safe)
        #expect(PasteProtection.check("ls\u{03}\u{15}\u{1b}", bracketed: false) == .safe)
    }

    /// `ESC [ 201 ~` asks also in a bracketed paste: the encoder makes the
    /// ESC a space (`PasteTests.aPastedTextCannotEndTheFrame`), so the frame
    /// holds, but text that holds it was made to break out.
    @Test func theEndOfAPasteAsksAlways() {
        #expect(PasteProtection.check("x\u{1b}[201~rm -rf ~", bracketed: true) == .ask([.endOfPaste]))
        #expect(PasteProtection.check("x\u{1b}[201~rm\n", bracketed: false) == .ask([.lineEnd, .endOfPaste]))
        #expect(PasteProtection.check("x[201~", bracketed: true) == .safe)
        // A combining mark after the `~` makes one character of it; the bytes still hold the end.
        #expect(PasteProtection.check("x\u{1b}[201~\u{301}rm -rf ~", bracketed: true) == .ask([.endOfPaste]))
    }

    /// The bytes the rule calls safe are the ones libghostty-vt's encoder
    /// makes spaces, read from the encoder itself.
    @Test func theSafeControlsAreTheOnesTheEncoderStrips() {
        let terminal = Terminal(columns: 20, rows: 3)
        for byte in UInt8(0)..<0x20 where byte != 0x0A && byte != 0x0D {
            let sent = terminal.pasteData(String(decoding: [0x61, byte, 0x62], as: UTF8.self))
            #expect((Array(sent) == [0x61, 0x20, 0x62]) == PasteProtection.stripped.contains(byte), "\(byte)")
        }
        #expect(Array(terminal.pasteData("a\u{7f}b")) == [0x61, 0x20, 0x62])
    }

    /// Without the control characters, the rule is the library's own
    /// (`ghostty_paste_is_safe`, which judges as if unbracketed).
    @Test func theRuleAgreesWithTheLibrary() {
        let samples = [
            "ls", "ls\n", "a\rb", "x\u{1b}[201~", "x\u{1b}[200~", "سلام\r\n", "\u{1b}", "a\tb", "[201~",
            "x\u{1b}[201~\u{301}",
        ]
        for sample in samples {
            var bytes = Array(sample.utf8).map { CChar(bitPattern: $0) }
            let library = ghostty_paste_is_safe(&bytes, bytes.count)
            #expect((PasteProtection.check(sample, bracketed: false) == .safe) == library, "\(sample.debugDescription)")
        }
    }

    /// tmux keeps mode 2004 on for every pane, so in front its pane decides.
    @Test func inTmuxThePaneDecides() {
        #expect(PasteProtection.bracketed(terminal: true, tmuxPane: .none))
        #expect(!PasteProtection.bracketed(terminal: false, tmuxPane: .none))
        #expect(PasteProtection.bracketed(terminal: true, tmuxPane: .known(true)))
        #expect(!PasteProtection.bracketed(terminal: true, tmuxPane: .known(false)))
        #expect(!PasteProtection.bracketed(terminal: false, tmuxPane: .known(true)))
        #expect(!PasteProtection.bracketed(terminal: true, tmuxPane: .unknown))
    }

    @Test func theQuestionShowsTheStartOfTheText() {
        let one = PasteProtection.question(for: "rm -rf build\n", reasons: [.lineEnd])
        #expect(one.title == "Paste 1 line?")
        #expect(one.lines == 1)
        #expect(one.preview == "rm -rf build")
        #expect(one.message.contains("bracketed paste"))

        let text = (1...8).map { "echo \($0)" }.joined(separator: "\r\n")
        let eight = PasteProtection.question(for: text, reasons: [.lineEnd], previewLines: 3)
        #expect(eight.title == "Paste 8 lines?")
        #expect(eight.preview == "echo 1\necho 2\necho 3\n…")

        let long = PasteProtection.question(for: String(repeating: "ا", count: 100) + "\n", reasons: [.lineEnd], width: 10)
        #expect(long.preview == String(repeating: "ا", count: 9) + "…")
    }

    @Test func theQuestionShowsHiddenControls() {
        let question = PasteProtection.question(
            for: "ls\u{0B}x\u{1b}[201~\tz\u{7f}", reasons: [.controlCharacter, .endOfPaste])
        #expect(question.preview == "ls\u{240B}x\u{241B}[201~\tz\u{2421}")
        #expect(question.message.contains("control characters"))
        #expect(question.message.contains("ESC [201~"))
    }
}
