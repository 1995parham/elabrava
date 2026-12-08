/// Where each cell of a right-to-left run shows, as the shaped line draws
/// it. A run is drawn as one line, and a letter of that line is not always
/// one cell wide: a space or a Latin digit of the main family is narrower
/// (8.4 points in a cell of 9), and a line that is more than 1% off its
/// cells is scaled to fill them (`Bidi.placement`). So the cells' edges
/// come from the line's carets (Core Text's `CTLineEnumerateCaretOffsets`
/// in the app), not from a mirror of the columns. The pointer, the
/// selection, the find highlights, the cursor, the composed text and the
/// input method's window all use these edges.
extension Bidi {
    /// Where a run's line starts and how much it is stretched: its origin,
    /// in points from the run's left edge, and its horizontal scale.
    public struct Placement: Sendable, Equatable {
        public var x: Double
        public var scale: Double

        public init(x: Double, scale: Double) {
            self.x = x
            self.scale = scale
        }
    }

    /// How a line of `width` points is put in `columns` cells: right-aligned
    /// to the run's last column when it is within 1% of the cells' width,
    /// else scaled from the run's first column to fill them (`fit`).
    public static func placement(width: Double, columns: Int, cellWidth: Double) -> Placement {
        let scale = fit(width: width, columns: columns, cellWidth: cellWidth)
        guard abs(scale - 1) > 0.01 else { return Placement(x: Double(columns) * cellWidth - width, scale: 1) }
        return Placement(x: 0, scale: scale)
    }

    /// One caret edge of a line: the UTF-16 index of a character, the
    /// offset in points from the line's origin, and whether it is the edge
    /// where the character starts in logical order (its leading edge; the
    /// right edge of a right-to-left letter, the left edge of a digit).
    public struct Caret: Sendable, Equatable {
        public var index: Int
        public var offset: Double
        public var leading: Bool

        public init(index: Int, offset: Double, leading: Bool) {
            self.index = index
            self.offset = offset
            self.leading = leading
        }
    }

    /// The two edges of one cell on the screen, in cells: where its text
    /// starts in logical order (`leading`) and where it ends (`trailing`).
    /// A right-to-left letter's leading edge is its right edge.
    public struct Edge: Sendable, Equatable {
        public var leading: Double
        public var trailing: Double

        public init(leading: Double, trailing: Double) {
            self.leading = leading
            self.trailing = trailing
        }

        public var left: Double { min(leading, trailing) }
        public var right: Double { max(leading, trailing) }
        public var span: Range<Double> { left..<right }

        /// The same edges `distance` cells to the right.
        func moved(by distance: Double) -> Edge { Edge(leading: leading + distance, trailing: trailing + distance) }
    }

    /// The edges of each cell of a run's line, in cells from the run's left
    /// edge. `units` is the length in UTF-16 of each cell's text in the
    /// line, in the program's order; `carets` are the line's caret edges.
    /// A cell takes the leading edge of its first character and the
    /// trailing edge of its last one that has a caret, so a letter with a
    /// mark or a ZWNJ is one cell. Cells that share one place (a ligature
    /// that gives no caret inside it, or a cell with no caret of its own)
    /// share its width evenly, in their order.
    public static func edges(units: [Int], carets: [Caret], placement: Placement, cellWidth: Double) -> [Edge] {
        guard cellWidth > 0, !units.isEmpty else { return [] }
        var leading: [Int: Double] = [:]
        var trailing: [Int: Double] = [:]
        for caret in carets {
            let x = (placement.x + caret.offset * placement.scale) / cellWidth
            if caret.leading { leading[caret.index] = x } else { trailing[caret.index] = x }
        }
        var found: [Edge?] = []
        var start = 0
        for count in units {
            let indices = start..<(start + max(count, 0))
            start = indices.upperBound
            guard let first = indices.lazy.compactMap({ leading[$0] }).first,
                let last = indices.reversed().lazy.compactMap({ trailing[$0] }).first
            else {
                found.append(nil)
                continue
            }
            found.append(Edge(leading: first, trailing: last))
        }
        guard found.contains(where: { $0 != nil }) else {
            return mirrored(Run(columns: 0..<units.count, rightToLeft: true))
        }
        // A cell with no caret is a point where its neighbour ends.
        var edges: [Edge] = []
        for (index, edge) in found.enumerated() {
            if let edge {
                edges.append(edge)
            } else {
                let point = edges.last?.trailing ?? found[(index + 1)...].lazy.compactMap { $0?.leading }.first ?? 0
                edges.append(Edge(leading: point, trailing: point))
            }
        }
        return sharing(edges)
    }

    /// The edges with each group of neighbouring cells that sit on one
    /// place split evenly over it.
    static func sharing(_ edges: [Edge]) -> [Edge] {
        let tolerance = 0.01
        func empty(_ edge: Edge) -> Bool { edge.right - edge.left < tolerance }
        func joins(_ edge: Edge, _ group: Edge) -> Bool {
            if abs(edge.left - group.left) < tolerance && abs(edge.right - group.right) < tolerance { return true }
            if empty(edge) { return edge.left > group.left - tolerance && edge.left < group.right + tolerance }
            if empty(group) { return group.left > edge.left - tolerance && group.left < edge.right + tolerance }
            return false
        }
        var result = edges
        var first = 0
        while first < edges.count {
            var group = edges[first]
            var end = first + 1
            while end < edges.count, joins(edges[end], group) {
                if empty(group) { group = edges[end] }
                end += 1
            }
            let count = end - first
            if count > 1 {
                let step = (group.trailing - group.leading) / Double(count)
                for (offset, index) in (first..<end).enumerated() {
                    result[index] = Edge(
                        leading: group.leading + step * Double(offset), trailing: group.leading + step * Double(offset + 1))
                }
            }
            first = end
        }
        return result
    }

    /// One cell per letter: the run's first cell shows at its last column.
    /// This is where the cells are when every letter is one cell wide, and
    /// where they are taken to be before the run is drawn.
    public static func mirrored(_ run: Run) -> [Edge] {
        let count = run.columns.count
        return (0..<count).map { Edge(leading: Double(count - $0), trailing: Double(count - 1 - $0)) }
    }

    /// The cells of one right-to-left run as its line shows them.
    public struct Layout: Sendable, Equatable {
        public var run: Run
        /// One edge for each column of the run, in the program's order, in
        /// cells from the grid's left edge.
        public var edges: [Edge]

        /// A run laid out with `edges` in cells from the run's left edge
        /// (`Bidi.edges`); with no edge for each column, mirrored.
        public init(run: Run, edges: [Edge]) {
            self.run = run
            let local = edges.count == run.columns.count ? edges : Bidi.mirrored(run)
            self.edges = local.map { $0.moved(by: Double(run.columns.lowerBound)) }
        }

        public init(mirrored run: Run) { self.init(run: run, edges: Bidi.mirrored(run)) }

        public func edge(of column: Int) -> Edge { edges[column - run.columns.lowerBound] }

        /// A place on the screen in cells as a place in the program's
        /// columns: the cell under it, and the share of the way from its
        /// leading edge to its trailing one.
        public func logicalX(_ x: Double) -> Double {
            let nearest = edges.indices.min { distance(x, to: edges[$0]) < distance(x, to: edges[$1]) } ?? 0
            let edge = edges[nearest]
            let width = edge.trailing - edge.leading
            let share = width == 0 ? 0 : min(max((x - edge.leading) / width, 0), 1)
            return min(Double(run.columns.lowerBound + nearest) + share, Double(run.columns.upperBound).nextDown)
        }

        private func distance(_ x: Double, to edge: Edge) -> Double {
            if x < edge.left { return edge.left - x }
            if x > edge.right { return x - edge.right }
            return 0
        }
    }

    /// The layout of `run` among `layouts`, mirrored when there is none.
    static func layout(of run: Run, in layouts: [Layout]) -> Layout {
        layouts.first { $0.run == run } ?? Layout(mirrored: run)
    }

    /// Where a cell shows on the screen, in cells: its own column outside a
    /// right-to-left run, its edges in the run's layout inside one.
    public static func span(of column: Int, in runs: [Run], layouts: [Layout] = []) -> Range<Double> {
        guard let run = rightToLeftRun(containing: column, in: runs) else { return Double(column)..<Double(column + 1) }
        return layout(of: run, in: layouts).edge(of: column).span
    }

    /// The left edge of a cell `width` columns wide (two for a wide
    /// character), in cells. Inside a right-to-left run it is the leftmost
    /// edge of its columns; outside one it is the cell's own column. The
    /// view draws an icon in a right-to-left run there, on its own, so that
    /// it is fitted to its cells as it is outside a run.
    public static func visualStart(_ column: Int, width: Int, in runs: [Run], layouts: [Layout] = []) -> Double {
        guard let run = rightToLeftRun(containing: column, in: runs) else { return Double(column) }
        let layout = layout(of: run, in: layouts)
        let columns = column..<min(column + max(width, 1), run.columns.upperBound)
        return columns.map { layout.edge(of: $0).left }.min() ?? Double(column)
    }

    /// Where selected columns show on the screen, in cells, left to right,
    /// the parts that touch joined.
    public static func visualSpans(_ selected: ClosedRange<Int>, in runs: [Run], layouts: [Layout] = []) -> [Range<Double>] {
        let spans = selected.map { span(of: $0, in: runs, layouts: layouts) }.sorted { $0.lowerBound < $1.lowerBound }
        var joined: [Range<Double>] = []
        for span in spans where !span.isEmpty {
            if let last = joined.last, span.lowerBound <= last.upperBound + 0.001 {
                joined[joined.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                joined.append(span)
            }
        }
        return joined
    }

    /// A place on the screen in cells, with the fraction, as a place in the
    /// program's columns: inside a right-to-left run, through the run's
    /// layout (mirrored when it has none), so a click on a Persian word
    /// reaches the cells of that word.
    public static func logicalX(_ x: Double, in runs: [Run], layouts: [Layout] = []) -> Double {
        guard let run = rightToLeftRun(containing: Int(x.rounded(.down)), in: runs) else { return x }
        return layout(of: run, in: layouts).logicalX(x)
    }
}
