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
    /// matrix in the font cascade, which macOS 27 applies; macOS 26 (the CI
    /// runner) draws the letters at their own width, 28 points for four
    /// cells of 9, so the view scales each run to its cells.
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

    enum Direction { case leftToRight, rightToLeft, neutral }

    /// The strong direction of a cell's first letter; digits, spaces and
    /// punctuation are neutral.
    static func direction(_ text: String) -> Direction {
        guard let scalar = text.unicodeScalars.first else { return .neutral }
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
