import Foundation
import Testing

@testable import ElabravaCore

@Suite struct SelectionTests {
    private func at(_ column: Int, _ row: Int) -> GridPoint { GridPoint(column: column, row: row) }

    @Test func pointsOrderAsTextFlows() {
        #expect(at(9, 0) < at(0, 1))
        #expect(at(2, 3) < at(3, 3))
        let upward = SelectionRange(start: at(4, 5), end: at(1, 2))
        #expect(upward.ordered.first == at(1, 2))
        #expect(upward.ordered.last == at(4, 5))
    }

    @Test func aShiftClickMovesTheNearerEnd() {
        let range = SelectionRange(start: at(5, 2), end: at(10, 4))
        // Before: the far end, the last, stays.
        #expect(range.extended(to: at(0, 1)) == SelectionRange(start: at(10, 4), end: at(0, 1)))
        // After: the first stays.
        #expect(range.extended(to: at(3, 6)) == SelectionRange(start: at(5, 2), end: at(3, 6)))
        // Inside: the end the person began at stays.
        #expect(range.extended(to: at(0, 3)) == SelectionRange(start: at(5, 2), end: at(0, 3)))
        let upward = SelectionRange(start: at(10, 4), end: at(5, 2))
        #expect(upward.extended(to: at(0, 3)) == SelectionRange(start: at(10, 4), end: at(0, 3)))
    }

    @Test func aPointBecomesACell() {
        let geometry = GridGeometry(cellWidth: 8.5, cellHeight: 17)
        let location = geometry.location(x: 21.25, y: 40)
        #expect(location == GridLocation(x: 2.5, y: 40.0 / 17))
        #expect(location.cell(columns: 80, rows: 24) == (2, 2))
        // Outside the grid: the nearest cell.
        #expect(GridLocation(x: -3, y: 99).cell(columns: 80, rows: 24) == (0, 23))
        #expect(GridLocation(x: 200, y: -1).cell(columns: 80, rows: 24) == (79, 0))
    }

    @Test func theGridFitsInsideThePaddingAndBelowTheTitleBar() {
        let geometry = GridGeometry(cellWidth: 8.5, cellHeight: 17)
        // (900 - 24) / 8.5 = 103.06; (560 - 24 - 28) / 17 = 29.88.
        #expect(geometry.grid(width: 900, height: 560, padding: 12, titlebar: 28) == (103, 29))
        #expect(geometry.grid(width: 900, height: 560, padding: 0, titlebar: 0) == (105, 32))
        // A view too small for a cell still has two columns and a row.
        #expect(geometry.grid(width: 10, height: 10, padding: 12, titlebar: 28) == (2, 1))
    }

    private func terminal(_ text: String, rows: Int = 3) -> Terminal {
        let terminal = Terminal(columns: 20, rows: rows)
        terminal.resize(columns: 20, rows: rows, cellWidth: 8, cellHeight: 16)
        terminal.write(text)
        return terminal
    }

    /// A click at `time` in seconds, double clicks within half a second.
    private func click(_ terminal: Terminal, _ x: Double, _ y: Double, time: Double = 0) {
        terminal.pressSelection(at: GridLocation(x: x, y: y), time: time, interval: 0.5)
        terminal.releaseSelection(at: GridLocation(x: x, y: y))
    }

    @Test func aDragSelectsCells() {
        let terminal = terminal("hola mar brava")
        terminal.pressSelection(at: GridLocation(x: 5.1, y: 0.5), time: 0, interval: 0.5)
        // A cell is in when the pointer passed its middle.
        terminal.dragSelection(to: GridLocation(x: 12.2, y: 0.5))
        #expect(terminal.selectedText == "mar bra")
        terminal.dragSelection(to: GridLocation(x: 12.9, y: 0.5))
        #expect(terminal.selectedText == "mar brav")
        #expect(terminal.screen().selected == [5...12, nil, nil])
        // A new click clears it.
        click(terminal, 1, 1, time: 2)
        #expect(terminal.selectedText == nil)
        #expect(terminal.screen().selected == [nil, nil, nil])
    }

    @Test func aDoubleClickSelectsAWordAndATripleClickTheLine() {
        let terminal = terminal("hola mar brava\r\nbye")
        click(terminal, 6.5, 0.5, time: 1)
        click(terminal, 6.5, 0.5, time: 1.2)
        #expect(terminal.selectedText == "mar")
        click(terminal, 6.5, 0.5, time: 1.4)
        #expect(terminal.selectedText == "hola mar brava")
        // Too slow for a double click: one cell, no selection yet.
        click(terminal, 1.5, 1.5, time: 5)
        click(terminal, 1.5, 1.5, time: 6)
        #expect(terminal.selectedText == nil)
    }

    @Test func persianIsCopiedInLogicalOrder() {
        let terminal = terminal("سلام دنیا")
        click(terminal, 1.5, 0.5, time: 1)
        click(terminal, 1.5, 0.5, time: 1.1)
        click(terminal, 1.5, 0.5, time: 1.2)
        #expect(terminal.selectedText == "سلام دنیا")
        terminal.selectAll()
        #expect(terminal.selectedText == "سلام دنیا")
    }

    @Test func aClickOnAPersianWordSelectsTheWordShownThere() {
        // "سلام دنیا" is in columns 0 to 8 and drawn mirrored: "سلام" shows
        // at 5 to 8, "دنیا" at 0 to 3.
        let terminal = terminal("سلام دنیا")
        click(terminal, 7.5, 0.5, time: 1)
        click(terminal, 7.5, 0.5, time: 1.1)
        #expect(terminal.selectedText == "سلام")
        #expect(terminal.screen().selected[0] == 0...3)
        // A drag over the shown "دنیا", from its right edge to its left.
        terminal.pressSelection(at: GridLocation(x: 3.9, y: 0.5), time: 5, interval: 0.5)
        terminal.dragSelection(to: GridLocation(x: 0.1, y: 0.5))
        terminal.releaseSelection(at: GridLocation(x: 0.1, y: 0.5))
        #expect(terminal.selectedText == "دنیا")
    }

    @Test func aShiftClickExtendsTheSelection() {
        let terminal = terminal("hola mar brava")
        click(terminal, 5.5, 0.5, time: 1)
        click(terminal, 5.5, 0.5, time: 1.1)
        #expect(terminal.selectedText == "mar")
        terminal.extendSelection(to: GridLocation(x: 10.5, y: 0.5))
        #expect(terminal.selectedText == "mar br")
        // Before the selection: its far end stays.
        terminal.extendSelection(to: GridLocation(x: 0.5, y: 0.5))
        #expect(terminal.selectedText == "hola mar br")
    }

    @Test func aDragAfterAShiftClickKeepsItsAnchor() {
        let terminal = terminal("hola mar brava")
        click(terminal, 5.5, 0.5, time: 1)
        click(terminal, 5.5, 0.5, time: 1.1)
        #expect(terminal.selectedText == "mar")
        let anchor = terminal.extendSelection(to: GridLocation(x: 10.5, y: 0.5))
        #expect(anchor == GridPoint(column: 5, row: 0))
        #expect(terminal.selectedText == "mar br")
        terminal.extendSelection(from: GridPoint(column: 5, row: 0), to: GridLocation(x: 9.5, y: 0.5))
        // The pointer crosses the anchor: the anchor stays, not the last drag point.
        terminal.extendSelection(from: GridPoint(column: 5, row: 0), to: GridLocation(x: 2.5, y: 0.5))
        #expect(terminal.selectedText == "la m")
    }

    @Test func theSelectionStaysOnItsTextWhileOutputArrives() {
        let terminal = terminal("first\r\nsecond\r\nthird", rows: 3)
        click(terminal, 1, 1, time: 1)
        click(terminal, 1, 1, time: 1.1)
        #expect(terminal.selectedText == "second")
        #expect(terminal.screen().selected[1] == 0...5)
        terminal.write("\r\nfourth")
        // The text moved up a row, and the selection with it.
        #expect(terminal.selectedText == "second")
        #expect(terminal.screen().selected[0] == 0...5)
        terminal.write("\r\nfifth\r\nsixth")
        // Now it is in the history: still selected, not in the viewport.
        #expect(terminal.selectedText == "second")
        #expect(terminal.screen().selected == [nil, nil, nil])
        terminal.scroll(rows: -2)
        #expect(terminal.screen().lines[0] == "second")
        #expect(terminal.screen().selected[0] == 0...5)
        terminal.clearSelection()
        #expect(terminal.selectionRange == nil)
    }
}
