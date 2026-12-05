/// How a row of cells splits for drawing: runs of left-to-right cells, drawn
/// one grapheme per cell, and runs of right-to-left text, drawn as one line
/// so that Persian letters join and the words read from the right.
///
/// The grid stays the program's: a run keeps its columns, and only the
/// order of the glyphs inside a right-to-left run changes on screen.
public enum Bidi {
    public struct Run: Sendable, Equatable {
        public var columns: Range<Int>
        public var rightToLeft: Bool
    }

    /// The runs of a row, given the text of each cell (empty for a blank cell
    /// or the second half of a wide character). A right-to-left run starts
    /// and ends with a right-to-left letter; the spaces and the neutral
    /// characters between two such letters belong to it, as in "سلام دنیا".
    /// The horizontal scale that makes a right-to-left line of `width`
    /// fill exactly `columns` cells. Vazir Code is fitted to the cell by a
    /// matrix in the font cascade, but a line can still be narrower than
    /// its cells: a ligature such as لا, or a space of the main family
    /// (8.4 points in a cell of 9), so the view scales such a run to them.
    public static func fit(width: Double, columns: Int, cellWidth: Double) -> Double {
        guard width > 0, columns > 0, cellWidth > 0 else { return 1 }
        return Double(columns) * cellWidth / width
    }

    public static func runs(_ cells: [String]) -> [Run] {
        let strong = cells.map(direction)
        var runs: [Run] = []
        var column = 0
        while column < cells.count {
            if strong[column] == .rightToLeft {
                var end = column + 1
                var last = column
                while end < cells.count, strong[end] != .leftToRight {
                    if strong[end] == .rightToLeft { last = end }
                    end += 1
                }
                runs.append(Run(columns: column..<(last + 1), rightToLeft: true))
                column = last + 1
            } else {
                var end = column + 1
                while end < cells.count, strong[end] != .rightToLeft { end += 1 }
                runs.append(Run(columns: column..<end, rightToLeft: false))
                column = end
            }
        }
        return runs
    }

    /// The right-to-left run that holds a column, nil when the column is
    /// in a left-to-right run or past the row's text.
    public static func rightToLeftRun(containing column: Int, in runs: [Run]) -> Run? {
        runs.first { $0.rightToLeft && $0.columns.contains(column) }
    }

    /// The column a cell shows at: inside a right-to-left run the glyphs
    /// are mirrored, so the run's first cell shows at its last column. It
    /// works both ways, from the program's column to the screen's and back.
    public static func visualColumn(_ column: Int, in runs: [Run]) -> Int {
        guard let run = rightToLeftRun(containing: column, in: runs) else { return column }
        return run.columns.lowerBound + run.columns.upperBound - 1 - column
    }

    /// The leftmost column that a cell `width` columns wide (two for a
    /// wide character) shows at. Inside a right-to-left run its last
    /// column is mirrored to the left; outside one it is the cell's own.
    /// The view draws an icon in a right-to-left run there, on its own, so
    /// that it is fitted to its cells as it is outside a run.
    public static func visualStart(_ column: Int, width: Int, in runs: [Run]) -> Int {
        guard runs.contains(where: { $0.rightToLeft && $0.columns.contains(column) }) else { return column }
        return visualColumn(column + max(width, 1) - 1, in: runs)
    }

    /// A place on the screen in cells, with the fraction, as a place in the
    /// program's columns: mirrored inside a right-to-left run, so a click
    /// on a Persian word reaches the cells of that word.
    public static func logicalX(_ x: Double, in runs: [Run]) -> Double {
        guard let run = rightToLeftRun(containing: Int(x.rounded(.down)), in: runs) else { return x }
        let mirrored = Double(run.columns.lowerBound + run.columns.upperBound) - x
        return min(mirrored, Double(run.columns.upperBound).nextDown)
    }

    /// Where selected columns show on the screen, in order, the ranges
    /// that touch joined: the part in a right-to-left run is mirrored.
    public static func visualColumns(_ selected: ClosedRange<Int>, in runs: [Run]) -> [ClosedRange<Int>] {
        let columns = selected.map { visualColumn($0, in: runs) }.sorted()
        var ranges: [ClosedRange<Int>] = []
        for column in columns {
            if let last = ranges.last, last.upperBound + 1 == column {
                ranges[ranges.count - 1] = last.lowerBound...column
            } else {
                ranges.append(column...column)
            }
        }
        return ranges
    }

    enum Direction { case leftToRight, rightToLeft, neutral }

    /// The strong direction of a cell's first letter; digits, spaces and
    /// punctuation are neutral. A character the app draws itself (box
    /// drawing, blocks, Powerline) is left to right: it ends a right-to-left
    /// run, so that a tmux border between two Persian panes keeps its column
    /// and is drawn to fill its cell. So is an image placeholder cell: the
    /// image keeps its columns, and the view draws no glyph for it.
    static func direction(_ text: String) -> Direction {
        guard let scalar = text.unicodeScalars.first else { return .neutral }
        if BoxDrawing.handles(text) || scalar == Cell.imagePlaceholder { return .leftToRight }
        if isRightToLeft(scalar) { return .rightToLeft }
        return scalar.properties.isAlphabetic ? .leftToRight : .neutral
    }

    /// Hebrew, Arabic (Persian with it), Syriac, Thaana, NKo and their
    /// presentation forms.
    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x1_0800...0x1_0FFF, 0x1_E800...0x1_EFFF:
            // Arabic-Indic and Persian digits are numbers, not letters.
            !(0x0660...0x0669).contains(scalar.value) && !(0x06F0...0x06F9).contains(scalar.value)
        default:
            false
        }
    }
}
