/// The lines of a cell's text: the underline in its five styles, the
/// strikethrough and the overline. Each is laid out in one cell of whole
/// device pixels and tiles with the next cell, so a line over many cells
/// has no breaks and a curly line keeps its wave.
public enum Decoration {
    /// The font's lines in one cell, in device pixels from the cell's top.
    public struct Metrics: Sendable, Equatable {
        public var width: Double
        public var height: Double
        /// From the cell's top to the baseline of its text.
        public var baseline: Double
        /// From the baseline down to the top of the underline.
        public var underline: Double
        /// From the baseline up to the middle of the strikethrough.
        public var strikethrough: Double
        /// From the baseline up to the bottom of the overline.
        public var overline: Double
        /// The width of each line.
        public var thickness: Double

        public init(
            width: Double, height: Double, baseline: Double, underline: Double, strikethrough: Double, overline: Double,
            thickness: Double
        ) {
            self.width = width
            self.height = height
            self.baseline = baseline
            self.underline = underline
            self.strikethrough = strikethrough
            self.overline = overline
            self.thickness = thickness
        }
    }

    public typealias Piece = BoxDrawing.Piece
    typealias Rect = BoxDrawing.Rect
    typealias Point = BoxDrawing.Point
    typealias Step = BoxDrawing.Step

    /// The pieces of an underline; empty for `.none`.
    public static func underline(_ style: Underline, _ metrics: Metrics) -> [Piece] {
        let thick = max(1, metrics.thickness.rounded())
        let width = metrics.width
        // Room below the line for its style, inside the cell.
        let room: Double =
            switch style {
            case .double: thick * 3
            case .curly: thick * 3
            default: thick
            }
        let top = min((metrics.baseline + metrics.underline).rounded(), metrics.height - room)
        func line(_ y: Double, from: Double = 0, to: Double? = nil) -> Piece {
            let end = to ?? width
            return .fill(Rect(x: from, y: y, width: end - from, height: thick), opacity: 1)
        }
        switch style {
        case .none:
            return []
        case .single:
            return [line(top)]
        case .double:
            return [line(top), line(top + thick * 2)]
        case .dotted:
            // Dots as wide as the line, with gaps as wide as the dots.
            let count = max(1, Int(width / (thick * 2)))
            let step = width / Double(count)
            return (0..<count).map { index in
                let from = (Double(index) * step).rounded()
                return line(top, from: from, to: from + (step / 2).rounded())
            }
        case .dashed:
            // Two dashes, each in the middle of its half of the cell.
            let half = width / 2
            return (0..<2).map { index in
                let start = Double(index) * half
                return line(top, from: (start + half / 6).rounded(), to: (start + half * 5 / 6).rounded())
            }
        case .curly:
            // One period of a wave per cell: up over the left half, down over
            // the right; the curves meet the next cell at the same slope. The
            // path goes on for half a period on each side, so that the clip
            // to the cell, not the flat ends of the stroke, cuts it at the
            // edges: the ends are at a slant and would leave a notch.
            let middle = top + thick
            let lift = thick / 0.75
            func half(from x: Double, up: Bool) -> Step {
                let y = up ? middle - lift : middle + lift
                return .curve(Point(x + width / 8, y), Point(x + width * 3 / 8, y), Point(x + width / 2, middle))
            }
            return [
                .stroke(
                    [
                        .move(Point(-width / 2, middle)), half(from: -width / 2, up: false), half(from: 0, up: true),
                        half(from: width / 2, up: false), half(from: width, up: true),
                    ], width: thick)
            ]
        }
    }

    /// The strikethrough, across the middle of the lowercase letters.
    public static func strikethrough(_ metrics: Metrics) -> Piece {
        let thick = max(1, metrics.thickness.rounded())
        let top = (metrics.baseline - metrics.strikethrough - thick / 2).rounded()
        return .fill(Rect(x: 0, y: top, width: metrics.width, height: thick), opacity: 1)
    }

    /// The overline, just above the capital letters; at the top of the
    /// cell it would look like the underline of the row above.
    public static func overline(_ metrics: Metrics) -> Piece {
        let thick = max(1, metrics.thickness.rounded())
        let top = max(0, (metrics.baseline - metrics.overline - thick).rounded())
        return .fill(Rect(x: 0, y: top, width: metrics.width, height: thick), opacity: 1)
    }

    /// Every line of a cell, in the order to draw them, with the colour each
    /// takes: `true` for the underline colour, `false` for the text's.
    public static func pieces(_ cell: Cell, _ metrics: Metrics) -> [(piece: Piece, underlineColor: Bool)] {
        var pieces = underline(cell.underline, metrics).map { ($0, true) }
        if cell.strikethrough { pieces.append((strikethrough(metrics), false)) }
        if cell.overline { pieces.append((overline(metrics), false)) }
        return pieces
    }
}
