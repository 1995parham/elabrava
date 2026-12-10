import Foundation
import GhosttyVt

/// The links on the screen: the OSC 8 hyperlinks the library keeps for each
/// cell, and the URLs in the text (`Links.find`).
extension Terminal {
    /// The links of the viewport, in its rows; the view underlines and
    /// opens these.
    public func links() -> [Link] { links(GHOSTTY_POINT_TAG_VIEWPORT) }

    /// The links of the bottom of the screen, where the program writes, in
    /// its rows: the control socket reads these, as it reads `activeScreen`.
    public func activeLinks() -> [Link] { links(GHOSTTY_POINT_TAG_ACTIVE) }

    /// The link of the viewport under a place, mirrored inside a
    /// right-to-left run as a click is; nil outside the grid.
    public func link(at location: GridLocation) -> Link? {
        guard location.x >= 0, location.y >= 0, location.x < Double(columns), location.y < Double(rowCount) else {
            return nil
        }
        let cell = logical(location).cell(columns: columns, rows: rowCount)
        return links().first { $0.contains(column: cell.column, row: cell.row) }
    }

    /// The links of the rows from `tag`'s first row on. The rows are read
    /// by their place in the whole screen, so a line that wraps past the top
    /// or the bottom edge is read on (up to `Links.contextRows` rows), and a
    /// URL that wraps off the edge is not cut.
    private func links(_ tag: GhosttyPointTag) -> [Link] {
        guard let lines = linkLines(tag) else { return [] }
        return Links.find(
            rows: lines.rows, wraps: lines.wraps, visible: lines.visible, continued: lines.continued, rules: linkRules)
    }

    /// The matches of the viewport that hints label (`Hints`), the ones
    /// nearest the cursor's row with the shortest labels: what a person
    /// sees, on the primary screen or the alternate one.
    public func hints(_ options: Hints.Options) -> [Hint] {
        guard let lines = linkLines(GHOSTTY_POINT_TAG_VIEWPORT) else { return [] }
        let found = Hints.find(
            rows: lines.rows, wraps: lines.wraps, visible: lines.visible, continued: lines.continued,
            patterns: options.patterns, rules: linkRules)
        let cursorRow = screen().cursorPlace?.row ?? rowCount - 1
        return Hints.labelled(found, cursorRow: cursorRow, alphabet: options.alphabet)
    }

    /// The rows from `tag`'s first row on, as `Links.find` and `Hints.find`
    /// take them. The rows are read by their place in the whole screen, so
    /// a line that wraps past the top or the bottom edge is read on (up to
    /// `Links.contextRows` rows).
    private func linkLines(
        _ tag: GhosttyPointTag
    ) -> (rows: [[LinkCell]], wraps: [Bool], visible: Range<Int>, continued: Bool)? {
        guard let first = ref(tag, column: 0, row: 0), let top = screenPoint(first)?.row else { return nil }
        var start = top
        while start > 0, top - start < Links.contextRows, linkRow(start - 1, cells: false)?.wraps == true { start -= 1 }
        let continued = start > 0 && linkRow(start - 1, cells: false)?.wraps == true
        var rows: [[LinkCell]] = []
        var wraps: [Bool] = []
        var row = start
        while row < top + rowCount || (wraps.last == true && row < top + rowCount + Links.contextRows) {
            guard let line = linkRow(row, cells: true) else { break }
            rows.append(line.cells)
            wraps.append(line.wraps)
            row += 1
        }
        return (rows, wraps, (top - start)..<(top - start + rowCount), continued)
    }

    /// A row of the whole screen: its cells (none unless `cells`) and
    /// whether it goes on in the next row; nil past the screen's end.
    private func linkRow(_ row: Int, cells: Bool) -> (cells: [LinkCell], wraps: Bool)? {
        guard var first = ref(GHOSTTY_POINT_TAG_SCREEN, column: 0, row: row) else { return nil }
        var wrapped = false
        var hasLinks = false
        var raw: GhosttyRow = 0
        if ghostty_grid_ref_row(&first, &raw) == GHOSTTY_SUCCESS {
            ghostty_row_get(raw, GHOSTTY_ROW_DATA_WRAP, &wrapped)
            ghostty_row_get(raw, GHOSTTY_ROW_DATA_HYPERLINK, &hasLinks)
        }
        guard cells else { return ([], wrapped) }
        let line = (0..<columns).map { column in
            ref(GHOSTTY_POINT_TAG_SCREEN, column: column, row: row).map { linkCell($0, hyperlinks: hasLinks) } ?? LinkCell(" ")
        }
        return (line, wrapped)
    }

    /// A cell's grapheme (a space when blank, empty for a wide character's
    /// spacer cells) and, when its row may have any, its OSC 8 URI.
    private func linkCell(_ ref: GhosttyGridRef, hyperlinks: Bool) -> LinkCell {
        var ref = ref
        var cell: GhosttyCell = 0
        var width = GHOSTTY_CELL_WIDE_NARROW
        if ghostty_grid_ref_cell(&ref, &cell) == GHOSTTY_SUCCESS { ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &width) }
        if width == GHOSTTY_CELL_WIDE_SPACER_TAIL || width == GHOSTTY_CELL_WIDE_SPACER_HEAD { return LinkCell("") }
        let text = graphemes(ref)
        return LinkCell(text.isEmpty ? " " : text, hyperlink: hyperlinks ? hyperlink(ref) : nil)
    }

    /// The OSC 8 URI of a cell; nil when it has none.
    private func hyperlink(_ ref: GhosttyGridRef) -> String? {
        var ref = ref
        var length = 0
        guard ghostty_grid_ref_hyperlink_uri(&ref, nil, 0, &length) == GHOSTTY_OUT_OF_SPACE, length > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard ghostty_grid_ref_hyperlink_uri(&ref, &bytes, bytes.count, &length) == GHOSTTY_SUCCESS else { return nil }
        return String(decoding: bytes.prefix(length), as: UTF8.self)
    }
}
