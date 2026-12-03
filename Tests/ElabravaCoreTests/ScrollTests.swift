import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ScrollTests {
    @Test func aTrackpadAddsItsFractionsIntoRows() {
        var scroll = ScrollAccumulator()
        // Rows of 16 points: 6 + 6 points is not a row yet, 6 more is one.
        #expect(scroll.rows(delta: 6, precise: true, rowHeight: 16) == 0)
        #expect(scroll.rows(delta: 6, precise: true, rowHeight: 16) == 0)
        #expect(scroll.rows(delta: 6, precise: true, rowHeight: 16) == -1)
        // 2 points were left; 30 more make two rows, 0 left.
        #expect(scroll.rows(delta: 30, precise: true, rowHeight: 16) == -2)
        #expect(scroll.rows(delta: -16, precise: true, rowHeight: 16) == 1)
    }

    @Test func aTurnTheOtherWayDropsWhatWasLeft() {
        var scroll = ScrollAccumulator()
        #expect(scroll.rows(delta: 15, precise: true, rowHeight: 16) == 0)
        // Without the drop, -2 would give nothing; with it, the fingers lead.
        #expect(scroll.rows(delta: -17, precise: true, rowHeight: 16) == 1)
        scroll.reset()
        #expect(scroll.rows(delta: 8, precise: true, rowHeight: 16) == 0)
        #expect(scroll.rows(delta: 0, precise: true, rowHeight: 16) == 0)
    }

    @Test func aWheelLineIsThreeRows() {
        var scroll = ScrollAccumulator()
        #expect(scroll.rows(delta: 1, precise: false, rowHeight: 16) == -3)
        #expect(scroll.rows(delta: -2, precise: false, rowHeight: 16) == 6)
        // An accelerated wheel sends fractions of a line.
        #expect(scroll.rows(delta: 0.2, precise: false, rowHeight: 16) == 0)
        #expect(scroll.rows(delta: 0.2, precise: false, rowHeight: 16) == -1)
    }

    /// A terminal of 3 rows with `count` numbered lines written to it.
    private func terminal(lines count: Int, settings: Settings = .standard) -> Terminal {
        let terminal = Terminal(columns: 20, rows: 3, settings: settings)
        terminal.resize(columns: 20, rows: 3, cellWidth: 8, cellHeight: 16)
        terminal.write((0..<count).map { "line \($0)" }.joined(separator: "\r\n"))
        return terminal
    }

    @Test func theViewportScrollsThroughTheHistory() {
        let terminal = terminal(lines: 10)
        #expect(terminal.screen().lines == ["line 7", "line 8", "line 9"])
        #expect(terminal.historyRows == 7)
        #expect(terminal.isAtBottom)
        terminal.scroll(rows: -2)
        #expect(terminal.screen().lines == ["line 5", "line 6", "line 7"])
        #expect(!terminal.isAtBottom)
        // The cursor is below the viewport, so it is not drawn.
        #expect(terminal.screen().cursor == nil)
        terminal.scroll(pages: -10)
        #expect(terminal.screen().lines == ["line 0", "line 1", "line 2"])
        terminal.scrollToBottom()
        #expect(terminal.screen().lines == ["line 7", "line 8", "line 9"])
        #expect(terminal.isAtBottom)
    }

    @Test func theActiveScreenIsTheBottomWhileTheViewportIsUp() {
        let terminal = terminal(lines: 10)
        terminal.scroll(rows: -4)
        #expect(terminal.screen().lines == ["line 3", "line 4", "line 5"])
        // An agent reads the bottom, with the cursor, and the person's
        // viewport stays on the history.
        let active = terminal.activeScreen()
        #expect(active.lines == ["line 7", "line 8", "line 9"])
        #expect(active.cursor != nil)
        #expect(terminal.screen().lines == ["line 3", "line 4", "line 5"])
        #expect(!terminal.isAtBottom)
        // New output reaches the active screen; the viewport keeps its text.
        terminal.write("\r\nline 10")
        #expect(terminal.activeScreen().lines == ["line 8", "line 9", "line 10"])
        #expect(terminal.screen().lines == ["line 3", "line 4", "line 5"])
    }

    @Test func shiftPageUpScrollsOnlyThePrimaryScreen() {
        let terminal = terminal(lines: 10)
        #expect(terminal.scrollPage(-1))
        #expect(terminal.screen().lines == ["line 4", "line 5", "line 6"])
        terminal.scrollToBottom()
        // The alternate screen has no history: the key goes to the program.
        terminal.write("\u{1b}[?1049h")
        #expect(!terminal.scrollPage(-1))
    }

    @Test func theScrollbackSettingLimitsTheHistory() {
        var settings = Settings.standard
        settings.scrollback = 0
        let terminal = terminal(lines: 10, settings: settings)
        #expect(terminal.historyRows == 0)
        terminal.scroll(rows: -2)
        #expect(terminal.screen().lines == ["line 7", "line 8", "line 9"])
    }

    @Test func theWheelMovesTheViewportOfAShell() {
        let terminal = terminal(lines: 10)
        #expect(terminal.wheel(rows: -3, at: GridLocation(x: 1, y: 1)).isEmpty)
        #expect(terminal.screen().lines == ["line 4", "line 5", "line 6"])
    }

    @Test func aProgramThatAskedForTheMouseGetsTheWheel() {
        let terminal = terminal(lines: 10)
        // Normal tracking with the SGR format, as vim and tmux ask.
        terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        #expect(terminal.reportsMouse)
        let up = terminal.wheel(rows: -2, at: GridLocation(x: 4.5, y: 1.5))
        #expect(String(decoding: up, as: UTF8.self) == "\u{1b}[<64;5;2M\u{1b}[<64;5;2M")
        let down = terminal.wheel(rows: 1, at: GridLocation(x: 0, y: 0))
        #expect(String(decoding: down, as: UTF8.self) == "\u{1b}[<65;1;1M")
        // The viewport stayed at the bottom.
        #expect(terminal.isAtBottom)
        let click = terminal.mouse(.press, button: .left, at: GridLocation(x: 2, y: 0))
        #expect(String(decoding: click, as: UTF8.self) == "\u{1b}[<0;3;1M")
        let release = terminal.mouse(.release, button: .left, at: GridLocation(x: 2, y: 0))
        #expect(String(decoding: release, as: UTF8.self) == "\u{1b}[<0;3;1m")
    }

    @Test func theAlternateScreenGetsArrowsForTheWheel() {
        let terminal = terminal(lines: 10)
        terminal.write("\u{1b}[?1049h")
        #expect(terminal.isAlternateScreen)
        #expect(!terminal.reportsMouse)
        let up = terminal.wheel(rows: -2, at: GridLocation(x: 0, y: 0))
        #expect(String(decoding: up, as: UTF8.self) == "\u{1b}[A\u{1b}[A")
        // In application cursor mode the arrow is ESC O B.
        terminal.write("\u{1b}[?1h")
        let down = terminal.wheel(rows: 1, at: GridLocation(x: 0, y: 0))
        #expect(String(decoding: down, as: UTF8.self) == "\u{1b}OB")
    }

    @Test func theWheelSendsWhatTheArrowKeysSend() {
        let terminal = terminal(lines: 10)
        // The alternate screen with the kitty protocol's flags 1 and 8
        // (report all keys as escape codes), as a modern program asks.
        terminal.write("\u{1b}[?1049h\u{1b}[>9u")
        let up = terminal.encode(KeyPress(keyCode: 0x7E), optionAsAlt: .none)
        let down = terminal.encode(KeyPress(keyCode: 0x7D), optionAsAlt: .none)
        #expect(!up.isEmpty && up != down)
        #expect(terminal.wheel(rows: -2, at: GridLocation(x: 0, y: 0)) == up + up)
        #expect(terminal.wheel(rows: 1, at: GridLocation(x: 0, y: 0)) == down)
    }

    @Test func noMouseNoReport() {
        let terminal = terminal(lines: 1)
        #expect(terminal.mouse(.press, button: .left, at: GridLocation(x: 0, y: 0)).isEmpty)
    }
}
