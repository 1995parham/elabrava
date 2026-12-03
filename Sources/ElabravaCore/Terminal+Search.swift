import Foundation
import GhosttyVt

/// A search of a terminal's history and screen, as the find bar and the
/// control socket's `search` use it. libghostty-vt's search (`search.h`)
/// finds the text, also across a row that wrapped, and keeps up with the
/// output; it compares ASCII letters in either case, so a query with an
/// upper-case letter keeps only the matches whose text is the query's
/// (smart case, `Search.isCaseSensitive`). Use it from the terminal's thread.
public final class TerminalSearch {
    private let terminal: Terminal
    private let search: GhosttySearch
    /// What it looks for; empty when it looks for nothing.
    public private(set) var query = ""
    /// The matches, the newest first: from the bottom of the screen up
    /// through the history. Their rows are those of the last `find` or
    /// `refresh`; `highlights` and `reveal` allow for the rows the history
    /// dropped since.
    public private(set) var matches: [SearchMatch] = []
    /// The index in `matches` of the match that Return moves from.
    public private(set) var current: Int?
    /// The seconds the last `find` or `refresh` took to run the search and
    /// read its matches.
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
        var made: GhosttySearch?
        precondition(ghostty_search_new(nil, &made, terminal.terminal) == GHOSTTY_SUCCESS && made != nil)
        search = made!
    }

    deinit {
        ghostty_tracked_grid_ref_free(anchor)
        ghostty_tracked_grid_ref_free(currentStart)
        ghostty_search_free(search)
    }

    /// Looks for `query`; the newest match becomes the current one. The
    /// viewport stays where it is (`reveal`).
    public func find(_ query: String) {
        self.query = query
        let bytes = Array(query.utf8)
        bytes.withUnsafeBufferPointer { buffer in
            var needle = GhosttyString(ptr: buffer.baseAddress, len: buffer.count)
            // An empty needle clears it.
            _ = ghostty_search_set(search, GHOSTTY_SEARCH_OPT_NEEDLE, &needle)
        }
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
    public var count: String { Search.count(current: current, total: matches.count, query: query) }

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

    /// Runs the search to the end of the output and reads its matches as
    /// places in the whole screen. A match is a snapshot that the next
    /// change of the terminal makes stale, so it is read at once.
    private func collect() {
        let clock = ContinuousClock()
        let started = clock.now
        defer {
            let took = (clock.now - started).components
            cost = Double(took.seconds) + Double(took.attoseconds) * 1e-18
        }
        matches = []
        width = terminal.columns
        if terminal.trackLastRow(&anchor), let row = anchor.flatMap(terminal.screenPoint(tracked:))?.row {
            anchorRow = row
        }
        guard !query.isEmpty, ghostty_search_run(search) == GHOSTTY_SUCCESS else { return }
        var buffer = GhosttySelectionBuffer(ptr: nil, cap: 0, len: 0)
        let sized = ghostty_search_get(search, GHOSTTY_SEARCH_DATA_MATCHES, &buffer)
        guard sized == GHOSTTY_OUT_OF_SPACE || sized == GHOSTTY_SUCCESS, buffer.len > 0 else { return }
        var found = [GhosttySelection](repeating: GhosttySelection(), count: buffer.len)
        let read = found.withUnsafeMutableBufferPointer { storage in
            buffer = GhosttySelectionBuffer(ptr: storage.baseAddress, cap: storage.count, len: 0)
            return ghostty_search_get(search, GHOSTTY_SEARCH_DATA_MATCHES, &buffer)
        }
        guard read == GHOSTTY_SUCCESS else { return }
        // Smart case: one formatter reads every match's text.
        let reader = Search.isCaseSensitive(query) ? TextReader(terminal) : nil
        let needle = Array(query.utf8)
        matches.reserveCapacity(buffer.len)
        for selection in found.prefix(buffer.len) {
            if let reader, !reader.reads(needle, in: selection) { continue }
            guard let start = terminal.screenPoint(selection.start), let end = terminal.screenPoint(selection.end)
            else { continue }
            matches.append(SearchMatch(start: start, end: end))
        }
    }
}

/// Reads the text of selections as the program wrote it, a row that only
/// wrapped joined to the next and nothing trimmed, with one formatter and
/// one buffer for all of them.
private final class TextReader {
    private let formatter: GhosttyFormatter?
    private var buffer: [UInt8] = []

    init(_ terminal: Terminal) {
        var made: GhosttyFormatter?
        guard ghostty_formatter_terminal_new(nil, &made, terminal.terminal) == GHOSTTY_SUCCESS, let made else {
            formatter = nil
            return
        }
        var on = true
        ghostty_formatter_set(made, GHOSTTY_FORMATTER_OPT_UNWRAP, &on)
        // Trim is on by default: a query that ends in a space would not match.
        var off = false
        ghostty_formatter_set(made, GHOSTTY_FORMATTER_OPT_TRIM, &off)
        formatter = made
    }

    deinit { ghostty_formatter_free(formatter) }

    /// Whether the text of `selection` is `bytes`, byte for byte. Text
    /// longer than `bytes` does not fit the buffer, so nothing longer is
    /// read.
    func reads(_ bytes: [UInt8], in selection: GhosttySelection) -> Bool {
        guard let formatter else { return false }
        var selection = selection
        guard ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection) == GHOSTTY_SUCCESS else {
            return false
        }
        if buffer.count != bytes.count { buffer = [UInt8](repeating: 0, count: bytes.count) }
        var written = 0
        let result = buffer.withUnsafeMutableBufferPointer { storage in
            ghostty_formatter_format_buf(formatter, storage.baseAddress, storage.count, &written)
        }
        return result == GHOSTTY_SUCCESS && written == bytes.count && buffer == bytes
    }
}

extension Terminal {
    /// Every match of `query` in the history and the screen, the newest
    /// first, as the find bar finds them. The viewport does not move.
    public func search(_ query: String) -> [SearchMatch] {
        let search = TerminalSearch(self)
        search.find(query)
        return search.matches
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
        guard column >= 0, row >= 0 else { return false }
        var point = GhosttyPoint()
        point.tag = tag
        point.value.coordinate = GhosttyPointCoordinate(x: UInt16(column), y: UInt32(row))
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
