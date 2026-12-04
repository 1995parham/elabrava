import Foundation
import Testing

@testable import ElabravaCore

@Suite struct IdentityTests {
    /// A terminal whose replies collect in `replies`.
    final class Replies {
        let terminal = Terminal(columns: 20, rows: 3)
        var data = Data()
        var text: String { String(decoding: data, as: UTF8.self) }

        init() { terminal.onReply = { [unowned self] in data.append($0) } }

        func ask(_ query: String) -> String {
            data = Data()
            terminal.write(query)
            return text
        }
    }

    @Test func primaryAttributesNameColourSelectiveEraseAndTheClipboard() {
        let replies = Replies()
        #expect(replies.ask("\u{1b}[c") == "\u{1b}[?62;6;22;52c")
        #expect(replies.ask("\u{1b}[0c") == "\u{1b}[?62;6;22;52c")
    }

    @Test func theClipboardIsLeftOutWhenProgramsMayNotWriteIt() {
        let replies = Replies()
        replies.terminal.clipboard.write = .deny
        #expect(replies.ask("\u{1b}[c") == "\u{1b}[?62;6;22c")
    }

    @Test func advertisingTheClipboardKeepsItsReadsDenied() {
        // DA1 52 says a program may write the clipboard; reading it stays
        // refused by default, with an empty answer, so neovim's paste
        // through OSC 52 gets nothing at once instead of waiting.
        let replies = Replies()
        #expect(replies.terminal.clipboard.read == .deny)
        #expect(replies.ask("\u{1b}[c").contains("52"))
        #expect(replies.ask("\u{1b}]52;c;?\u{1b}\\") == "\u{1b}]52;c;\u{1b}\\")
    }

    @Test func secondaryAndTertiaryAttributes() {
        let replies = Replies()
        #expect(replies.ask("\u{1b}[>c") == "\u{1b}[>1;0;0c")
        #expect(replies.ask("\u{1b}[=c") == "\u{1b}P!|00000000\u{1b}\\")
    }

    @Test func xtversionNamesElabravaAndItsVersion() {
        let replies = Replies()
        // No app bundle in the tests: the test version.
        #expect(Terminal.version == "0.0.0")
        #expect(replies.ask("\u{1b}[>q") == "\u{1b}P>|Elabrava 0.0.0\u{1b}\\")
    }

    @Test func xtgettcapNamesTheTerminfoEntryOfTerm() {
        let replies = Replies()
        // "TN" in hex; the answer is the name in hex.
        let name = Terminal.terminfoName.utf8.map { String(format: "%02X", $0) }.joined()
        // The tests run without the app's compiled entry (`TerminfoTests`).
        #expect(Terminal.terminfoName == "xterm-256color")
        #expect(replies.ask("\u{1b}P+q544E\u{1b}\\") == "\u{1b}P1+r544E=\(name)\u{1b}\\")
        // A full reset keeps it.
        replies.terminal.write("\u{1b}c")
        #expect(replies.ask("\u{1b}P+q544E\u{1b}\\") == "\u{1b}P1+r544E=\(name)\u{1b}\\")
    }

    @Test func theAdvertisedSelectiveEraseKeepsProtectedText() {
        // DECSCA protects "ab"; DECSEL erases only "cd".
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("\u{1b}[1\"qab\u{1b}[0\"qcd\u{1b}[?2K")
        #expect(terminal.screen().lines[0] == "ab")
    }
}
