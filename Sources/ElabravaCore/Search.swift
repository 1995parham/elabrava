/// A match of a search in the whole screen, the history included: from its
/// first cell to its last, both included. A match on a row that wrapped
/// goes on at the start of the next row.
public struct SearchMatch: Sendable, Equatable, Hashable {
    public var start: GridPoint
    public var end: GridPoint

    public init(start: GridPoint, end: GridPoint) {
        self.start = start
        self.end = end
    }

    /// The columns of `row` it covers, in the program's order; nil when it
    /// covers none. A row between its first and its last is covered whole,
    /// `width` columns.
    public func columns(onRow row: Int, width: Int) -> ClosedRange<Int>? {
        guard row >= start.row, row <= end.row, width > 0 else { return nil }
        let first = row == start.row ? start.column : 0
        let last = row == end.row ? end.column : width - 1
        return first <= last ? first...last : nil
    }
}

/// The columns of one row of the viewport that a search found, as the view
/// highlights them; `current` is the match that Return moves to.
public struct SearchHighlight: Sendable, Equatable {
    public var columns: ClosedRange<Int>
    public var current: Bool

    public init(columns: ClosedRange<Int>, current: Bool) {
        self.columns = columns
        self.current = current
    }
}

/// The rules of the find bar that need no terminal.
public enum Search {
    /// Smart case: a query with an upper-case letter matches only that
    /// case; one without matches either case.
    public static func isCaseSensitive(_ query: String) -> Bool {
        query.contains { $0.isUppercase }
    }

    /// The text of the find bar's count: "3 of 12", "No matches", or empty
    /// when there is no query.
    public static func count(current: Int?, total: Int, query: String) -> String {
        if query.isEmpty { return "" }
        guard total > 0 else { return "No matches" }
        return "\((current ?? 0) + 1) of \(total)"
    }

    /// The milliseconds the find bar waits after output before it searches
    /// again: 100, or four times the seconds the last search took
    /// (`cost`), so that a search of a long history takes at most a fifth
    /// of the main thread while output comes.
    public static func refreshDelay(cost: Double) -> Int {
        max(100, Int((cost * 4000).rounded(.up)))
    }

    /// The highlights of each row of a viewport whose top row is `top` in
    /// the whole screen: `rows` rows of `columns` columns. `current` indexes
    /// `matches`.
    public static func highlights(
        _ matches: [SearchMatch], current: Int?, top: Int, rows: Int, columns: Int
    ) -> [[SearchHighlight]] {
        var out = [[SearchHighlight]](repeating: [], count: max(rows, 0))
        let bottom = top + rows - 1
        for (index, match) in matches.enumerated() where match.end.row >= top && match.start.row <= bottom {
            for row in max(match.start.row, top)...min(match.end.row, bottom) {
                guard let range = match.columns(onRow: row, width: columns) else { continue }
                out[row - top].append(SearchHighlight(columns: range, current: index == current))
            }
        }
        return out
    }

    /// The viewport's new top row so that `match` shows, nil when it shows
    /// already. A match out of view goes to the middle of the screen.
    public static func reveal(_ match: SearchMatch, top: Int, rows: Int) -> Int? {
        guard match.start.row < top || match.end.row >= top + rows else { return nil }
        return max(match.start.row - rows / 2, 0)
    }
}
