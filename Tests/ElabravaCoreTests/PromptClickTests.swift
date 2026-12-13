import Foundation
import Testing

@testable import ElabravaCore

/// A click on the prompt's input moves the shell's cursor there
/// (`docs/specs/shell-integration.md`, "A click on the prompt").
@Suite struct PromptClickTests {
    // MARK: The decision

    @Test func theArrowsCountCharactersFromTheCursorToTheClick() {
        let cells = [PromptClick.Cell](repeating: .text, count: 6)
        #expect(PromptClick.moves(cells: cells, cursor: 6, click: 2) == -4)
        #expect(PromptClick.moves(cells: cells, cursor: 1, click: 4) == 3)
        #expect(PromptClick.moves(cells: cells, cursor: 3, click: 3) == 0)
    }

    @Test func aWideCharacterCountsOnceAndItsSecondCellIsItsOwnPlace() {
        // "日本x": 日 in 0 and 1, 本 in 2 and 3, x in 4; the cursor after x.
        let cells: [PromptClick.Cell] = [.text, .wideTail, .text, .wideTail, .text]
        #expect(PromptClick.moves(cells: cells, cursor: 5, click: 3) == -2)
        #expect(PromptClick.moves(cells: cells, cursor: 5, click: 1) == -3)
        #expect(PromptClick.moves(cells: cells, cursor: 0, click: 4) == 2)
        // A row's last cell that a wide character did not fit in is no character.
        let wrapped: [PromptClick.Cell] = [.text, .wideHead, .text, .wideTail]
        #expect(PromptClick.moves(cells: wrapped, cursor: 0, click: 2) == 1)
    }

    @Test func aClickPastTheEndGoesToTheEndAndARightPromptIsPastIt() {
        // "ab", blanks, then a right prompt "~/x"; the cursor after "a".
        let cells: [PromptClick.Cell] = [.text, .text, .blank, .blank, .text, .text, .text]
        #expect(PromptClick.moves(cells: cells, cursor: 1, click: 3) == 1)
        #expect(PromptClick.moves(cells: cells, cursor: 1, click: 5) == 1)
        #expect(PromptClick.moves(cells: cells, cursor: 2, click: 6) == 0)
    }

    @Test func aCursorOrAClickOffTheLineSendsNothing() {
        let cells = [PromptClick.Cell](repeating: .text, count: 3)
        #expect(PromptClick.moves(cells: cells, cursor: 4, click: 1) == nil)
        #expect(PromptClick.moves(cells: cells, cursor: 1, click: 3) == nil)
        #expect(PromptClick.moves(cells: cells, cursor: -1, click: 1) == nil)
    }

    @Test func onlyAWaitingShellOnThePrimaryScreenWithTheSettingOnTakesTheClick() {
        let applies = { (enabled: Bool, waiting: Bool, alternate: Bool, mouse: Bool, tmux: Bool) in
            PromptClick.applies(
                enabled: enabled, waiting: waiting, alternateScreen: alternate, reportsMouse: mouse, tmux: tmux)
        }
        #expect(applies(true, true, false, false, false))
        #expect(!applies(false, true, false, false, false))
        #expect(!applies(true, false, false, false, false))
        #expect(!applies(true, true, true, false, false))
        #expect(!applies(true, true, false, true, false))
        #expect(!applies(true, true, false, false, true))
    }

    @Test func theSettingIsOnByDefault() {
        #expect(Settings.defaults.clickMovesCursor)
        #expect(!Settings(config: ConfigFile(text: "[shell_integration]\nclick_moves_cursor = false\n")).clickMovesCursor)
        let refused = Settings(config: ConfigFile(text: "[shell_integration]\nclick_moves_cursor = 0\n"))
        #expect(refused.clickMovesCursor)
        #expect(refused.refused == ["shell_integration.click_moves_cursor"])
    }

    // MARK: On a terminal

    /// A terminal whose shell steps go into a log, at a prompt "$ ".
    final class Shell {
        let terminal: Terminal
        let log = CommandLog()

        init(columns: Int = 30, input: String) {
            terminal = Terminal(columns: columns, rows: 6, settings: .standard)
            terminal.onPrompt = { [unowned self] in log.record($0, in: terminal, at: 0) }
            terminal.write("out\r\n\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}\(input)")
        }

        /// The arrows for a click in the middle of a cell of the viewport.
        func click(column: Int, row: Int = 1) -> Int? {
            terminal.promptClick(at: GridLocation(x: Double(column) + 0.5, y: Double(row) + 0.5), in: log)
        }
    }

    @Test func aClickOnTheInputMovesByItsCharactersAndThePromptTakesNone() {
        let shell = Shell(input: "ls -l x")
        // The input starts in column 2; the cursor is after "x", in column 9.
        #expect(shell.click(column: 5) == -4)
        #expect(shell.click(column: 2) == -7)
        #expect(shell.click(column: 9) == 0)
        #expect(shell.click(column: 20) == 0)
        // The prompt itself and the output above are not the input.
        #expect(shell.click(column: 0) == nil)
        #expect(shell.click(column: 1, row: 0) == nil)
        // Below the input's line.
        #expect(shell.click(column: 3, row: 2) == nil)
        shell.terminal.write("\u{1b}[4D")
        #expect(shell.click(column: 8) == 3)
    }

    @Test func theArrowsFollowApplicationCursorMode() {
        let shell = Shell(input: "ab")
        #expect(shell.terminal.arrowKeys(-2) == Data("\u{1b}[D\u{1b}[D".utf8))
        #expect(shell.terminal.arrowKeys(1) == Data("\u{1b}[C".utf8))
        #expect(shell.terminal.arrowKeys(0).isEmpty)
        shell.terminal.write("\u{1b}[?1h")
        #expect(shell.terminal.arrowKeys(-1) == Data("\u{1b}OD".utf8))
    }

    @Test func wideCharactersAndWrappedRowsAreOneLine() {
        // 10 columns: "$ " and 12 characters wrap into the next row.
        let shell = Shell(columns: 10, input: "abcdefghijkl")
        #expect(shell.click(column: 0, row: 2) == -4)
        #expect(shell.click(column: 3, row: 1) == -11)
        let wide = Shell(input: "日本 x")
        // 日 in columns 2 and 3, 本 in 4 and 5, the space in 6, x in 7.
        #expect(wide.click(column: 5) == -3)
        #expect(wide.click(column: 3) == -4)
        #expect(wide.click(column: 7) == -1)
    }

    @Test func aClickOnAPersianLetterGoesToThatLetter() {
        // "سلام" in columns 2 to 5, drawn mirrored: م shows in column 2 and
        // س in column 5. The cursor is after م, in column 6.
        let shell = Shell(input: "سلام")
        #expect(shell.click(column: 5) == -4)
        #expect(shell.click(column: 2) == -1)
        #expect(shell.click(column: 3) == -2)
    }

    @Test func aRightPromptIsPastTheEnd() {
        // The shell writes a right prompt in column 25, then puts the
        // cursor back after "ls".
        let shell = Shell(input: "ls\u{1b}[26G~/x\u{1b}[5G")
        #expect(shell.click(column: 26) == 0)
        #expect(shell.click(column: 10) == 0)
        #expect(shell.click(column: 2) == -2)
    }

    @Test func aRunningCommandAnotherLineAndTheAlternateScreenTakeNoClick() {
        let running = Shell(input: "sleep 9\r\n\u{1b}]133;C;cmdline_url=sleep%209\u{07}")
        #expect(running.click(column: 4) == nil)
        // A second line of the input (a quote left open): the cursor is
        // not on the input's first line.
        let lines = Shell(input: "echo 'a\r\n> b")
        #expect(lines.click(column: 3) == nil)
        #expect(lines.click(column: 1, row: 2) == nil)
        let alternate = Shell(input: "vi")
        alternate.terminal.write("\u{1b}[?1049h")
        #expect(alternate.click(column: 2) == nil)
    }
}
