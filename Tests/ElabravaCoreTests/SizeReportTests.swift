import Foundation
import Testing

@testable import ElabravaCore

/// XTWINOPS size queries and the in-band reports of mode 2048, read through `onReply`.
@Suite struct SizeReportTests {
    /// A terminal of 30 by 5 cells, each 16 by 32 pixels, and what it answers.
    private func terminal() -> (Terminal, () -> String) {
        let terminal = Terminal(columns: 30, rows: 5)
        terminal.resize(columns: 30, rows: 5, cellWidth: 16, cellHeight: 32)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        return (
            terminal,
            {
                defer { replies = Data() }
                return String(decoding: replies, as: UTF8.self)
            }
        )
    }

    @Test func theCellSizeIsAnsweredInPixels() {
        let (terminal, replies) = terminal()
        terminal.write("\u{1B}[16t")
        #expect(replies() == "\u{1B}[6;32;16t")
    }

    @Test func theTextAreaIsAnsweredInPixels() {
        let (terminal, replies) = terminal()
        terminal.write("\u{1B}[14t")
        #expect(replies() == "\u{1B}[4;160;480t")
    }

    @Test func theGridIsAnsweredInCells() {
        let (terminal, replies) = terminal()
        terminal.write("\u{1B}[18t")
        #expect(replies() == "\u{1B}[8;5;30t")
        terminal.write("\u{1B}[19t")
        #expect(replies() == "\u{1B}[9;5;30t")
    }

    @Test func theAnswerFollowsAResize() {
        let (terminal, replies) = terminal()
        terminal.resize(columns: 40, rows: 6, cellWidth: 18, cellHeight: 36)
        terminal.write("\u{1B}[18t\u{1B}[16t")
        #expect(replies() == "\u{1B}[8;6;40t\u{1B}[6;36;18t")
    }

    @Test func modeTwentyFortyEightReportsEachResize() {
        let (terminal, replies) = terminal()
        // Turning it on reports the size at once.
        terminal.write("\u{1B}[?2048h")
        #expect(replies() == "\u{1B}[48;5;30;160;480t")
        terminal.resize(columns: 40, rows: 6, cellWidth: 16, cellHeight: 32)
        #expect(replies() == "\u{1B}[48;6;40;192;640t")
        // A new font size keeps the grid and changes the cell.
        terminal.resize(columns: 40, rows: 6, cellWidth: 20, cellHeight: 40)
        #expect(replies() == "\u{1B}[48;6;40;240;800t")
        // The same size again is no resize.
        terminal.resize(columns: 40, rows: 6, cellWidth: 20, cellHeight: 40)
        #expect(replies().isEmpty)
    }

    @Test func noReportWithoutModeTwentyFortyEight() {
        let (terminal, replies) = terminal()
        terminal.resize(columns: 40, rows: 6, cellWidth: 16, cellHeight: 32)
        #expect(replies().isEmpty)
        terminal.write("\u{1B}[?2048h\u{1B}[?2048l")
        _ = replies()
        terminal.resize(columns: 30, rows: 5, cellWidth: 16, cellHeight: 32)
        #expect(replies().isEmpty)
    }

    @Test func aCellIsWholeDevicePixels() {
        #expect(Terminal.pixels(points: 8.4, scale: 2) == 17)
        #expect(Terminal.pixels(points: 8.4, scale: 1) == 8)
        #expect(Terminal.pixels(points: 17, scale: 2) == 34)
        #expect(Terminal.pixels(points: 0, scale: 2) == 1)
        #expect(Terminal.pixels(points: 8, scale: 0) == 1)
    }
}
