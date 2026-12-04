import Foundation
import Testing

@testable import ElabravaCore

@Suite struct PasteTests {
    private func string(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func aPasteWithoutBracketsEndsEachLineWithAReturn() {
        let terminal = Terminal(columns: 20, rows: 3)
        #expect(string(terminal.pasteData("ls\nسلام\r\npwd")) == "ls\rسلام\rpwd")
    }

    @Test func aProgramThatSetMode2004GetsThePasteFramed() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("\u{1b}[?2004h")
        #expect(string(terminal.pasteData("echo a\techo b\nls")) == "\u{1b}[200~echo a\techo b\nls\u{1b}[201~")
        terminal.write("\u{1b}[?2004l")
        #expect(string(terminal.pasteData("a\nb")) == "a\rb")
    }

    @Test func aPastedTextCannotEndTheFrame() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("\u{1b}[?2004h")
        let data = string(terminal.pasteData("x\u{1b}[201~rm -rf ~\n"))
        #expect(data.hasPrefix("\u{1b}[200~") && data.hasSuffix("\u{1b}[201~"))
        #expect(data.components(separatedBy: "\u{1b}").count == 3, "\(data.debugDescription)")
    }

    @Test func anEmptyPasteSendsNothing() {
        #expect(Terminal(columns: 20, rows: 3).pasteData("").isEmpty)
    }

    @Test func filePathsAreQuotedForAShell() {
        #expect(PastedFiles.text(["/Users/p/a.txt"]) == "/Users/p/a.txt")
        #expect(PastedFiles.text(["/Users/p/My File (1).txt", "/tmp/a$b"]) == #"/Users/p/My\ File\ \(1\).txt /tmp/a\$b"#)
        #expect(PastedFiles.text(["/Users/p/سند 'نهایی'.pdf"]) == #"/Users/p/سند\ \'نهایی\'.pdf"#)
    }
}
