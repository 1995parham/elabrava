import Foundation
import Testing

@testable import ElabravaCore

@Suite struct TerminalTests {
    @Test func textAndColoursReachTheScreen() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("hola \u{1b}[31mmar\u{1b}[0m\r\nbrava")
        let screen = terminal.screen()
        #expect(screen.rows.count == 3)
        #expect(screen.rows[0].count == 20)
        #expect(screen.lines == ["hola mar", "brava", ""])
        // "mar" in the theme's red, "hola" in its foreground.
        #expect(screen.rows[0][5].foreground == Settings.defaults.palette[1])
        #expect(screen.rows[0][0].foreground == Settings.defaults.foreground)
        #expect(screen.background == Settings.defaults.background)
        #expect(screen.cursor?.column == 5)
        #expect(screen.cursor?.row == 1)
    }

    @Test func persianIsKeptInLogicalOrder() {
        let terminal = Terminal(columns: 20, rows: 2)
        terminal.write("سلام دنیا")
        #expect(terminal.screen().lines[0] == "سلام دنیا")
    }

    @Test func theCursorShowsOnItsLetterInPersianText() {
        let terminal = Terminal(columns: 20, rows: 2)
        // Three cells to the left: the cursor is on "ن" (column 6), which
        // shows at column 2.
        terminal.write("سلام دنیا\u{1b}[3D")
        let screen = terminal.screen()
        #expect(screen.cursor?.column == 6)
        #expect(screen.cursorPlace?.column == 2)
        #expect(screen.cursorPlace?.row == 0)
        // Past the run, and in Latin text, it shows at its column.
        terminal.write("\u{1b}[3C\r\necho")
        #expect(terminal.screen().cursorPlace?.column == 4)
        #expect(terminal.screen().cursorPlace?.row == 1)
    }

    @Test func aWideCharacterIsMarked() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write("\u{4E2D}a\u{F121}")
        let row = terminal.screen().rows[0]
        #expect(row[0].wide && row[1].text.isEmpty && !row[1].wide)
        #expect(!row[2].wide)
        // An icon is one column, as a private use character is.
        #expect(row[3].text == "\u{F121}" && !row[3].wide)
    }

    @Test func aProgramCanAskForANotification() {
        let terminal = Terminal(columns: 20, rows: 2)
        var asked: [String] = []
        terminal.onNotification = { title, body in asked.append("\(title)|\(body)") }
        terminal.write("\u{1b}]9;build done\u{07}")
        terminal.write("\u{1b}]777;notify;tests;all green\u{07}")
        #expect(asked == ["|build done", "tests|all green"])
    }

    @Test func aNotificationsTextIsCleaned() {
        let terminal = Terminal(columns: 20, rows: 2)
        var asked: [String] = []
        terminal.onNotification = { title, body in asked.append("\(title)|\(body)") }
        terminal.write("\u{1b}]777;notify;a\u{202E}b;c\u{85}d\u{200B}e\u{07}")
        #expect(asked == ["ab|c de"])
    }

    @Test func theTitleAndTheBellReachTheApp() {
        let terminal = Terminal(columns: 20, rows: 2)
        var titles: [String] = []
        var bells = 0
        terminal.onTitle = { titles.append($0) }
        terminal.onBell = { bells += 1 }
        terminal.write("\u{1b}]2;Cala Montjoi\u{07}\u{07}")
        #expect(titles == ["Cala Montjoi"])
        #expect(terminal.title == "Cala Montjoi")
        #expect(bells == 1)
    }

    @Test func aQueryIsAnswered() {
        let terminal = Terminal(columns: 20, rows: 2)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        terminal.write("ab\u{1b}[6n")
        #expect(String(decoding: replies, as: UTF8.self) == "\u{1b}[1;3R")
    }

    /// `tmux -CC` writes the DCS that starts control mode, which the app
    /// does not speak: the terminal drops the protocol's lines, answers
    /// nothing, and shows what comes after the DCS ends.
    @Test func tmuxControlModeIsDroppedWithNoHarm() {
        let terminal = Terminal(columns: 30, rows: 3)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        terminal.write("$ tmux -CC\r\n\u{1b}P1000p%begin 1 1 0\n%end 1 1 0\n%window-add @1\n")
        terminal.write("%output %0 \\033[2Jhola\n%exit\n\u{1b}\\")
        terminal.write("$ ")
        #expect(terminal.screen().lines == ["$ tmux -CC", "$", ""])
        #expect(replies.isEmpty)
    }

    @Test func resizeChangesTheGrid() {
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.resize(columns: 30, rows: 5, cellWidth: 8, cellHeight: 16)
        let screen = terminal.screen()
        #expect(screen.rows.count == 5)
        #expect(screen.rows[0].count == 30)
    }
}
