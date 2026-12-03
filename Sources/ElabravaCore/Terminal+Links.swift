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

    private func links(_ tag: GhosttyPointTag) -> [Link] {
        var rows: [[LinkCell]] = []
        var wraps: [Bool] = []
        for row in 0..<rowCount {
            var cells: [LinkCell] = []
            cells.reserveCapacity(columns)
            var wrapped = false
            var hasLinks = false
            if var first = ref(tag, column: 0, row: row) {
                var raw: GhosttyRow = 0
                if ghostty_grid_ref_row(&first, &raw) == GHOSTTY_SUCCESS {
                    ghostty_row_get(raw, GHOSTTY_ROW_DATA_WRAP, &wrapped)
                    ghostty_row_get(raw, GHOSTTY_ROW_DATA_HYPERLINK, &hasLinks)
                }
            }
            for column in 0..<columns {
                guard let ref = ref(tag, column: column, row: row) else {
                    cells.append(LinkCell(" "))
                    continue
                }
                cells.append(linkCell(ref, hyperlinks: hasLinks))
            }
            rows.append(cells)
            wraps.append(wrapped)
        }
        return Links.find(rows: rows, wraps: wraps)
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
