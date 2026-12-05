/// A cell in the whole screen, the history included: row 0 is the oldest
/// row the terminal keeps. Points order as text flows: by row, then by
/// column.
public struct GridPoint: Sendable, Equatable, Comparable, Hashable {
    public var column: Int
    public var row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    public static func < (lhs: GridPoint, rhs: GridPoint) -> Bool {
        (lhs.row, lhs.column) < (rhs.row, rhs.column)
    }
}

/// A selection by its two ends, both included. `start` is where the person
/// began, so it can come after `end` when they dragged up or to the left.
public struct SelectionRange: Sendable, Equatable {
    public var start: GridPoint
    public var end: GridPoint

    public init(start: GridPoint, end: GridPoint) {
        self.start = start
        self.end = end
    }

    /// The ends in the order of the text.
    public var ordered: (first: GridPoint, last: GridPoint) {
        start <= end ? (start, end) : (end, start)
    }

    /// The selection after a Shift-click on `point`: a click before the
    /// selection or after it moves the nearer end there and keeps the far
    /// one; a click inside keeps the end the person began at.
    public func extended(to point: GridPoint) -> SelectionRange {
        let (first, last) = ordered
        if point < first { return SelectionRange(start: last, end: point) }
        if point > last { return SelectionRange(start: first, end: point) }
        return SelectionRange(start: start, end: point)
    }
}

/// A place on the grid in cells, with the fraction: `x` 2.5 is the middle
/// of the third column. It can be outside the grid, as in a drag past an
/// edge.
public struct GridLocation: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The cell under it; a place outside the grid takes the nearest cell,
    /// so a drag past an edge selects to that edge.
    public func cell(columns: Int, rows: Int) -> (column: Int, row: Int) {
        let column = Int(x.rounded(.down))
        let row = Int(y.rounded(.down))
        return (min(max(column, 0), max(columns, 1) - 1), min(max(row, 0), max(rows, 1) - 1))
    }
}

/// The size of a cell in points, so a point of a view becomes a place on
/// the grid. A point is relative to the top left of the grid.
public struct GridGeometry: Sendable, Equatable {
    public var cellWidth: Double
    public var cellHeight: Double

    public init(cellWidth: Double, cellHeight: Double) {
        self.cellWidth = max(cellWidth, 1)
        self.cellHeight = max(cellHeight, 1)
    }

    public func location(x: Double, y: Double) -> GridLocation {
        GridLocation(x: x / cellWidth, y: y / cellHeight)
    }

    /// The columns and rows that fit in a view of `width` by `height`
    /// points, inside `padding` on each side and below a title bar
    /// `titlebar` points high: at least two columns and one row.
    public func grid(width: Double, height: Double, padding: Double, titlebar: Double) -> (columns: Int, rows: Int) {
        let columns = Int((width - 2 * padding) / cellWidth)
        let rows = Int((height - 2 * padding - titlebar) / cellHeight)
        return (max(columns, 2), max(rows, 1))
    }
}
