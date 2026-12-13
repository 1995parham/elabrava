import Foundation
import GhosttyVt

/// A click on the prompt's input (`PromptClick`): the terminal reads the
/// input's line from its cells and gives the arrows' bytes through its key
/// encoder, so application cursor mode is respected.
extension Terminal {
    /// The arrows a click at `location` (a place in the viewport as the
    /// view draws it) sends to move the shell's cursor there: negative for
    /// left, positive for right. Nil when the click is not on the input of
    /// the prompt that waits now, or the cursor is not on that input's line.
    /// The caller checks the rest of `PromptClick.applies`.
    public func promptClick(at location: GridLocation, in log: CommandLog) -> Int? {
        guard (0..<rowCount).contains(Int(location.y.rounded(.down))), let input = log.waitingInput(in: self),
            let cursor = cursorPoint, let top = viewportTop
        else { return nil }
        // A Persian run is drawn in another order: the click's cell is the
        // one the program wrote there.
        let cell = logical(location).cell(columns: columns, rows: rowCount)
        let click = GridPoint(column: cell.column, row: top + cell.row)
        let rows = inputRows(from: input.row)
        let index = { (point: GridPoint) -> Int? in
            guard point >= input, rows.contains(point.row) else { return nil }
            return (point.row - input.row) * self.columns + point.column - input.column
        }
        guard let cursorIndex = index(cursor), let clickIndex = index(click) else { return nil }
        return PromptClick.moves(cells: promptCells(rows: rows, from: input), cursor: cursorIndex, click: clickIndex)
    }

    /// The bytes of `moves` presses of the left arrow (negative) or the
    /// right arrow (positive), each through the key encoder.
    public func arrowKeys(_ moves: Int) -> Data {
        guard moves != 0, let arrow = KeyChord(named: moves < 0 ? "left" : "right") else { return Data() }
        let bytes = arrow.bytes(in: self)
        return Data(repeatElement(bytes, count: abs(moves)).joined())
    }

    /// The rows of the whole screen that hold the input's line: its first
    /// row and each row that the row before wrapped into.
    private func inputRows(from first: Int) -> ClosedRange<Int> {
        var last = first
        while wraps(row: last), ref(GHOSTTY_POINT_TAG_SCREEN, column: 0, row: last + 1) != nil { last += 1 }
        return first...last
    }

    private func wraps(row: Int) -> Bool {
        guard var first = ref(GHOSTTY_POINT_TAG_SCREEN, column: 0, row: row) else { return false }
        var raw: GhosttyRow = 0
        var wrapped = false
        if ghostty_grid_ref_row(&first, &raw) == GHOSTTY_SUCCESS { ghostty_row_get(raw, GHOSTTY_ROW_DATA_WRAP, &wrapped) }
        return wrapped
    }

    /// The input line's cells, from where the input starts.
    private func promptCells(rows: ClosedRange<Int>, from input: GridPoint) -> [PromptClick.Cell] {
        rows.flatMap { row in
            ((row == input.row ? input.column : 0)..<columns).map { column in
                ref(GHOSTTY_POINT_TAG_SCREEN, column: column, row: row).map(promptCell) ?? .blank
            }
        }
    }

    private func promptCell(_ ref: GhosttyGridRef) -> PromptClick.Cell {
        var ref = ref
        var cell: GhosttyCell = 0
        var width = GHOSTTY_CELL_WIDE_NARROW
        if ghostty_grid_ref_cell(&ref, &cell) == GHOSTTY_SUCCESS { ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &width) }
        if width == GHOSTTY_CELL_WIDE_SPACER_TAIL { return .wideTail }
        if width == GHOSTTY_CELL_WIDE_SPACER_HEAD { return .wideHead }
        return graphemes(ref).isEmpty ? .blank : .text
    }
}
