import Foundation
import GhosttyVt

/// A search of a terminal's history and screen, as the find bar and the
/// control socket's `search` use it. The library's search compares bytes,
/// so the app searches the text itself (`SearchText`): it reads every row
/// with the library's formatter, joins a row that wrapped to the next,
/// folds the text as the command palette does, and finds the query, or a
/// regular expression (`SearchQuery`), then turns each match into its
/// cells. Use it from the terminal's thread.
public final class TerminalSearch {
    private let terminal: Terminal
    /// What it looks for; empty when it looks for nothing.
    public var query: String { pattern.text }
    /// Whether the query is a regular expression.
    public var regex: Bool { pattern.regex }
    /// Why the regular expression finds nothing; nil when it can find.
    public var problem: String? { pattern.problem }
    private var pattern = SearchQuery("")
    /// The matches, the newest first: from the bottom of the screen up
    /// through the history. Their rows are those of the last `find` or
    /// `refresh`; `highlights` and `reveal` allow for the rows the history
    /// dropped since.
    public private(set) var matches: [SearchMatch] = []
    /// False when a regular expression ran out of time
    /// (`Control.Pattern.regexBudget`): the matches are the newest ones.
    public private(set) var complete = true
    /// The index in `matches` of the match that Return moves from.
    public private(set) var current: Int?
    /// The seconds the last `find` or `refresh` took to read the text,
    /// search it and place its matches.
    public private(set) var cost = 0.0
    /// The cells the find bar covers: `reveal` scrolls a match out from
    /// under it.
    public var cover: SearchCover?
    /// The last row of the screen when the matches were read, followed by
    /// the library. A full history drops its oldest rows as output comes,
    /// and every row of the whole screen moves up by as many: so do the
    /// matches, and this row tells how far.
    private var anchor: GhosttyTrackedGridRef?
    /// The anchor's row when the matches were read.
    private var anchorRow = 0
    /// The width when the matches were read. A new width rewraps the rows,
    /// so the matches show nothing until the next `refresh`.
    private var width = 0
    /// The first cell of the current match, followed by the library through
    /// dropped and rewrapped rows, so `refresh` keeps the same match.
    private var currentStart: GhosttyTrackedGridRef?

    public init(_ terminal: Terminal) {
        self.terminal = terminal
    }

    deinit {
        ghostty_tracked_grid_ref_free(anchor)
        ghostty_tracked_grid_ref_free(currentStart)
    }

    /// Looks for `query`, a regular expression with `regex`; the newest
    /// match becomes the current one. The viewport stays where it is
    /// (`reveal`).
    public func find(_ query: String, regex: Bool = false) {
        pattern = SearchQuery(query, regex: regex)
        collect()
        current = matches.isEmpty ? nil : 0
        trackCurrent()
    }

    /// Catches up with the output since the last call, or with a new width:
    /// the current match stays current when it is still there.
    public func refresh() {
        guard !query.isEmpty else { return }
        let kept = currentStart.flatMap(terminal.screenPoint(tracked:))
        let index = current ?? 0
        collect()
        current =
            matches.isEmpty
            ? nil : kept.flatMap { start in matches.firstIndex { $0.start == start } } ?? min(index, matches.count - 1)
        trackCurrent()
    }
    /// The next match, toward the older output, round to the newest after
    /// the oldest; the viewport scrolls to it.
    public func next() { move(1) }

    /// The previous match, toward the newer output.
    public func previous() { move(-1) }

    private func move(_ step: Int) {
        guard !matches.isEmpty else { return }
        current = ((current ?? -step) + step + matches.count) % matches.count
        trackCurrent()
        reveal()
    }

    /// Scrolls the viewport so the current match shows.
    public func reveal() {
        guard let current, let top = terminal.viewportTop, let shift,
            let row = Search.reveal(
                matches[current], top: top - shift, rows: terminal.rowCount, columns: terminal.columns, cover: cover)
        else { return }
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
        behavior.value.row = max(row + shift, 0)
        ghostty_terminal_scroll_viewport(terminal.terminal, behavior)
    }

    /// "3 of 12" for the find bar.
    public var count: String {
        Search.count(current: current, total: matches.count, query: query, complete: complete, problem: problem)
    }

    /// What to highlight on each row of the viewport; nothing while the
    /// matches cannot be placed (`shift`).
    public func highlights() -> [[SearchHighlight]] {
        guard let top = terminal.viewportTop, let shift else { return [] }
        return Search.highlights(
            matches, current: current, top: top - shift, rows: terminal.rowCount, columns: terminal.columns)
    }

    /// How many rows the matches moved since they were read: negative when
    /// the history dropped rows. Nil when the width changed or every row
    /// since then was dropped, until the next `refresh`.
    private var shift: Int? {
        guard terminal.columns == width, let anchor, let row = terminal.screenPoint(tracked: anchor)?.row else {
            return nil
        }
        return row - anchorRow
    }

    /// Follows the current match's first cell where it is now.
    private func trackCurrent() {
        guard let current, let shift else {
            ghostty_tracked_grid_ref_free(currentStart)
            currentStart = nil
            return
        }
        let start = matches[current].start
        terminal.track(&currentStart, GridPoint(column: start.column, row: start.row + shift))
    }

    /// Reads the text of the history and the screen, searches it and
    /// places its matches in the whole screen.
    private func collect() {
        let clock = ContinuousClock()
        let started = clock.now
        defer {
            let took = (clock.now - started).components
            cost = Double(took.seconds) + Double(took.attoseconds) * 1e-18
        }
        matches = []
        complete = true
        width = terminal.columns
        if terminal.trackLastRow(&anchor), let row = anchor.flatMap(terminal.screenPoint(tracked:))?.row {
            anchorRow = row
        }
        guard !pattern.findsNothing else { return }
        (matches, complete) = terminal.find(pattern)
    }
}

extension Terminal {
    /// Every match of `query` (a regular expression with `regex`) in the
    /// history and the screen, the newest first, as the find bar finds
    /// them. The viewport does not move.
    public func search(_ query: String, regex: Bool = false) -> [SearchMatch] {
        find(SearchQuery(query, regex: regex)).matches
    }

    /// The matches of `query` in the history and the screen, the newest
    /// first, and whether the search read everything.
    public func find(_ query: SearchQuery) -> (matches: [SearchMatch], complete: Bool) {
        guard let text = SearchRows(self) else { return ([], true) }
        let found = text.bytes.withUnsafeBufferPointer {
            SearchText.find(
                query, text: $0, rows: text.rows, wraps: text.wraps, budget: Control.Pattern.regexBudget)
        }
        var cells: [Int: [(column: Int, wide: Bool)]] = [:]
        /// The cell of a scalar of a row: the scalar's place in an ASCII row,
        /// else from the row's text when it is simple (`SearchCells`), else
        /// read from the row's cells.
        func cell(_ place: TextPlace) -> (column: Int, wide: Bool) {
            guard !text.ascii[place.row] else { return (place.scalar, false) }
            if cells[place.row] == nil {
                let bytes = text.bytes[text.rows[place.row]]
                cells[place.row] =
                    SearchCells.columns(String(decoding: bytes, as: UTF8.self).unicodeScalars)
                    ?? scalarCells(row: place.row)
            }
            let row = cells[place.row]!
            return row.isEmpty ? (0, false) : row[min(place.scalar, row.count - 1)]
        }
        let matches = found.matches.map { match in
            let first = cell(match.start)
            let last = cell(match.end)
            return SearchMatch(
                start: GridPoint(column: first.column, row: match.start.row),
                end: GridPoint(column: min(last.column + (last.wide ? 1 : 0), columns - 1), row: match.end.row))
        }
        return (matches, found.complete)
    }

    /// The cell of each scalar of a row's text, as the formatter writes it:
    /// a blank cell is a space, and a wide character's spacer cells write
    /// nothing.
    func scalarCells(row: Int) -> [(column: Int, wide: Bool)] {
        var out: [(column: Int, wide: Bool)] = []
        for column in 0..<columns {
            guard var ref = ref(GHOSTTY_POINT_TAG_SCREEN, column: column, row: row) else { break }
            var cell: GhosttyCell = 0
            var width = GHOSTTY_CELL_WIDE_NARROW
            if ghostty_grid_ref_cell(&ref, &cell) == GHOSTTY_SUCCESS { ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &width) }
            if width == GHOSTTY_CELL_WIDE_SPACER_TAIL || width == GHOSTTY_CELL_WIDE_SPACER_HEAD { continue }
            var content = GHOSTTY_CELL_CONTENT_CODEPOINT
            ghostty_cell_get(cell, GHOSTTY_CELL_DATA_CONTENT_TAG, &content)
            let scalars = content == GHOSTTY_CELL_CONTENT_CODEPOINT_GRAPHEME ? max(graphemes(ref).unicodeScalars.count, 1) : 1
            out.append(contentsOf: repeatElement((column, width == GHOSTTY_CELL_WIDE_WIDE), count: scalars))
        }
        return out
    }

    /// The row of the whole screen at the top of the viewport.
    var viewportTop: Int? {
        ref(GHOSTTY_POINT_TAG_VIEWPORT, column: 0, row: 0).flatMap(screenPoint)?.row
    }

    /// Points `tracked` at a cell of the whole screen, made on first use.
    /// The library moves it with its cell as rows scroll, are dropped from
    /// the history or rewrap. False when the cell is not there.
    @discardableResult
    func track(_ tracked: inout GhosttyTrackedGridRef?, _ point: GridPoint) -> Bool {
        track(&tracked, GHOSTTY_POINT_TAG_SCREEN, column: point.column, row: point.row)
    }

    /// Points `tracked` at the first cell of the screen's last row.
    func trackLastRow(_ tracked: inout GhosttyTrackedGridRef?) -> Bool {
        track(&tracked, GHOSTTY_POINT_TAG_ACTIVE, column: 0, row: rowCount - 1)
    }

    private func track(_ tracked: inout GhosttyTrackedGridRef?, _ tag: GhosttyPointTag, column: Int, row: Int) -> Bool {
        guard let point = point(tag, column: column, row: row) else { return false }
        if let tracked { return ghostty_tracked_grid_ref_set(tracked, terminal, point) == GHOSTTY_SUCCESS }
        return ghostty_terminal_grid_ref_track(terminal, point, &tracked) == GHOSTTY_SUCCESS
    }

    /// Where a tracked cell is now in the whole screen; nil when its row
    /// was dropped.
    func screenPoint(tracked: GhosttyTrackedGridRef) -> GridPoint? {
        var coordinate = GhosttyPointCoordinate()
        guard ghostty_tracked_grid_ref_point(tracked, GHOSTTY_POINT_TAG_SCREEN, &coordinate) == GHOSTTY_SUCCESS
        else { return nil }
        return GridPoint(column: Int(coordinate.x), row: Int(coordinate.y))
    }
}

/// The text of every row of the whole screen, as the library's formatter
/// writes it with no unwrap and no trim: one line per row, a blank cell as
/// a space, nothing after the last cell written, and the second half of a
/// wide character as nothing. One formatter call reads it all.
private struct SearchRows {
    var bytes: [UInt8] = []
    /// Each row's range of `bytes`, from row 0 of the whole screen.
    var rows: [Range<Int>] = []
    /// Whether each row goes on in the next.
    var wraps: [Bool] = []
    /// Whether each row's text is ASCII, so its scalars are its columns.
    var ascii: [Bool] = []

    init?(_ terminal: Terminal) {
        var formatter: GhosttyFormatter?
        guard ghostty_formatter_terminal_new(nil, &formatter, terminal.terminal) == GHOSTTY_SUCCESS, let formatter else {
            return nil
        }
        defer { ghostty_formatter_free(formatter) }
        var off = false
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &off)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &off)
        var text: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard ghostty_formatter_format_alloc(formatter, nil, &text, &length) == GHOSTTY_SUCCESS else { return nil }
        defer { ghostty_free(nil, text, length) }
        if let text { bytes = Array(UnsafeBufferPointer(start: text, count: length)) }
        let total = terminal.historyRows + terminal.rowCount
        var start = 0
        var isASCII = true
        for index in 0...bytes.count where rows.count < total {
            guard index < bytes.count, bytes[index] != 0x0A else {
                rows.append(start..<index)
                ascii.append(isASCII)
                start = index + 1
                isASCII = true
                continue
            }
            if bytes[index] >= 0x80 { isASCII = false }
        }
        wraps = rows.indices.map { row in
            guard var first = terminal.ref(GHOSTTY_POINT_TAG_SCREEN, column: 0, row: row) else { return false }
            var raw: GhosttyRow = 0
            var wrapped = false
            if ghostty_grid_ref_row(&first, &raw) == GHOSTTY_SUCCESS { ghostty_row_get(raw, GHOSTTY_ROW_DATA_WRAP, &wrapped) }
            return wrapped
        }
    }
}

/// The cells of a row's text without reading them, for the scripts whose
/// cells the text alone gives: Latin, Greek, Cyrillic, Hebrew, Arabic and
/// Persian, with their marks and the zero-width joiners. There each scalar
/// of width 1 takes a cell and each of width 0 joins the cell before, with
/// grapheme clustering (mode 2027) on or off. Reading the cells costs far
/// more, and a search of a long Persian history finds many rows.
enum SearchCells {
    /// The cell of each scalar; nil when a scalar is outside those scripts
    /// (wide, an emoji, a prepend such as U+0600) or a mark starts the row.
    static func columns(_ scalars: String.UnicodeScalarView) -> [(column: Int, wide: Bool)]? {
        var out: [(column: Int, wide: Bool)] = []
        var column = -1
        for scalar in scalars {
            guard isSimple(scalar.value) else { return nil }
            if ghostty_unicode_codepoint_width(scalar.value) != 0 {
                column += 1
            } else if column < 0 {
                return nil
            }
            out.append((column, false))
        }
        return out
    }

    private static func isSimple(_ value: UInt32) -> Bool {
        switch value {
        case 0x20...0x7E, 0xA0...0xAC, 0xAE...0x52F: true  // Latin, marks, Greek, Cyrillic; not the soft hyphen
        case 0x591...0x5F4: true  // Hebrew
        case 0x606...0x61B, 0x61D...0x6DC, 0x6DE...0x6FF: true  // Arabic: not the prepends or the letter mark
        case 0x750...0x77F, 0xFB50...0xFDFF, 0xFE70...0xFEFE: true  // Arabic supplement and presentation forms
        case 0x200C, 0x200D, 0x2010...0x2027: true  // the joiners, dashes, quotes and the ellipsis
        default: false
        }
    }
}
