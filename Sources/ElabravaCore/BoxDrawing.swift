/// Box drawing (U+2500 to U+257F), block elements (U+2580 to U+259F) and
/// the Powerline triangles and half circles (U+E0B0 to U+E0B7), drawn by
/// the app instead of the font, so that each one fills its cell exactly and
/// tmux borders, htop meters and status bar caps join between rows and
/// columns, at any line height.
///
/// The shapes are data here; `pieces` lays one out in a cell of whole device
/// pixels, and the view only fills and strokes what it gives.
public enum BoxDrawing {
    /// The weight of one arm of a line character.
    public enum Weight: Sendable, Equatable {
        case none, light, heavy, double
    }

    /// The four arms of a line character, each from the cell's centre to the
    /// middle of one edge.
    public struct Arms: Sendable, Equatable {
        public var up: Weight
        public var right: Weight
        public var down: Weight
        public var left: Weight
    }

    public enum Axis: Sendable, Equatable {
        case horizontal, vertical
    }

    /// The four corners a rounded corner can join.
    public enum Corner: Sendable, Equatable {
        /// ╭, ╮, ╯ and ╰: the arms it has.
        case downRight, downLeft, upLeft, upRight
    }

    /// What a character is made of.
    public enum Shape: Sendable, Equatable {
        case lines(Arms)
        /// A light or heavy line across the cell, broken into `count` dashes.
        case dashed(Axis, Weight, count: Int)
        case rounded(Corner)
        /// ╱ (`rising`), ╲ (`falling`) or ╳ (both).
        case diagonal(rising: Bool, falling: Bool)
        /// Rectangles in eighths of the cell (left, top, right, bottom), at an
        /// opacity: 1 for the blocks, less for the shades ░▒▓.
        case blocks([Eighths], opacity: Double)
        /// A Powerline triangle that points right or left, solid or as a
        /// thin chevron.
        case triangle(pointsRight: Bool, solid: Bool)
        /// A Powerline half circle, round on the right or on the left, solid
        /// or as a thin arc: half an ellipse as tall as the cell, so the
        /// caps of a tmux status bar fill a cell of any line height.
        case halfCircle(roundRight: Bool, solid: Bool)
    }

    /// A rectangle in eighths of a cell, from the top left corner.
    public struct Eighths: Sendable, Equatable {
        public var left: Int
        public var top: Int
        public var right: Int
        public var bottom: Int

        public init(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }
    }

    public struct Point: Sendable, Equatable {
        public var x: Double
        public var y: Double

        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Rect: Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// One step of a stroked path.
    public enum Step: Sendable, Equatable {
        case move(Point)
        case line(Point)
        /// A cubic Bézier curve with two control points.
        case curve(Point, Point, Point)
    }

    /// What the view draws, in device pixels from the cell's top left corner
    /// (y grows down), in the cell's colour.
    public enum Piece: Sendable, Equatable {
        case fill(Rect, opacity: Double)
        case polygon([Point])
        /// A closed path, filled.
        case path([Step])
        /// A path stroked at `width` with flat ends, clipped to the cell.
        case stroke([Step], width: Double)
    }

    /// Whether the app draws this character itself.
    public static func handles(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return false }
        return shape(scalar) != nil
    }

    /// The shape of a character, nil when the font draws it.
    public static func shape(_ scalar: Unicode.Scalar) -> Shape? {
        let value = scalar.value
        switch value {
        case 0x2504...0x250B: return dashes[Int(value - 0x2504)]
        case 0x254C...0x254F: return dashes[Int(value - 0x254C) + 8]
        case 0x256D: return .rounded(.downRight)
        case 0x256E: return .rounded(.downLeft)
        case 0x256F: return .rounded(.upLeft)
        case 0x2570: return .rounded(.upRight)
        case 0x2571: return .diagonal(rising: true, falling: false)
        case 0x2572: return .diagonal(rising: false, falling: true)
        case 0x2573: return .diagonal(rising: true, falling: true)
        case 0x2500...0x257F: return arms(lines[Int(value - 0x2500)]).map(Shape.lines)
        case 0x2580...0x259F: return blocks[Int(value - 0x2580)]
        case 0xE0B0: return .triangle(pointsRight: true, solid: true)
        case 0xE0B1: return .triangle(pointsRight: true, solid: false)
        case 0xE0B2: return .triangle(pointsRight: false, solid: true)
        case 0xE0B3: return .triangle(pointsRight: false, solid: false)
        case 0xE0B4: return .halfCircle(roundRight: true, solid: true)
        case 0xE0B5: return .halfCircle(roundRight: true, solid: false)
        case 0xE0B6: return .halfCircle(roundRight: false, solid: true)
        case 0xE0B7: return .halfCircle(roundRight: false, solid: false)
        default: return nil
        }
    }

    /// The width of a light line in a cell of this width, in pixels; a heavy
    /// line is twice as wide.
    public static func lightWidth(cellWidth: Double) -> Double {
        max(1, (cellWidth / 8).rounded())
    }

    /// The pieces of a character in a cell of `width` by `height` device
    /// pixels; empty when the app does not draw it.
    public static func pieces(_ text: String, width: Double, height: Double) -> [Piece] {
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1, let shape = shape(scalar) else {
            return []
        }
        let layout = Layout(width: width, height: height)
        switch shape {
        case .lines(let arms): return layout.lines(arms)
        case .dashed(let axis, let weight, let count): return layout.dashed(axis, weight, count: count)
        case .rounded(let corner): return [layout.rounded(corner)]
        case .diagonal(let rising, let falling): return layout.diagonal(rising: rising, falling: falling)
        case .blocks(let rects, let opacity): return rects.map { .fill(layout.rect($0), opacity: opacity) }
        case .triangle(let right, let solid): return [layout.triangle(pointsRight: right, solid: solid)]
        case .halfCircle(let right, let solid): return [layout.halfCircle(roundRight: right, solid: solid)]
        }
    }

    // MARK: The table

    /// The arms of U+2500 to U+257F, up, right, down and left: `.` none,
    /// `l` light, `h` heavy, `d` double. The dashed, rounded and diagonal
    /// characters are "????" here and have their own cases in `shape`.
    static let lines: [String] = [
        // 2500 ─ ━ │ ┃ ┄ ┅ ┆ ┇ ┈ ┉ ┊ ┋ ┌ ┍ ┎ ┏
        ".l.l", ".h.h", "l.l.", "h.h.", "????", "????", "????", "????",
        "????", "????", "????", "????", ".ll.", ".hl.", ".lh.", ".hh.",
        // 2510 ┐ ┑ ┒ ┓ └ ┕ ┖ ┗ ┘ ┙ ┚ ┛ ├ ┝ ┞ ┟
        "..ll", "..lh", "..hl", "..hh", "ll..", "lh..", "hl..", "hh..",
        "l..l", "l..h", "h..l", "h..h", "lll.", "lhl.", "hll.", "llh.",
        // 2520 ┠ ┡ ┢ ┣ ┤ ┥ ┦ ┧ ┨ ┩ ┪ ┫ ┬ ┭ ┮ ┯
        "hlh.", "hhl.", "lhh.", "hhh.", "l.ll", "l.lh", "h.ll", "l.hl",
        "h.hl", "h.lh", "l.hh", "h.hh", ".lll", ".llh", ".hll", ".hlh",
        // 2530 ┰ ┱ ┲ ┳ ┴ ┵ ┶ ┷ ┸ ┹ ┺ ┻ ┼ ┽ ┾ ┿
        ".lhl", ".lhh", ".hhl", ".hhh", "ll.l", "ll.h", "lh.l", "lh.h",
        "hl.l", "hl.h", "hh.l", "hh.h", "llll", "lllh", "lhll", "lhlh",
        // 2540 ╀ ╁ ╂ ╃ ╄ ╅ ╆ ╇ ╈ ╉ ╊ ╋ ╌ ╍ ╎ ╏
        "hlll", "llhl", "hlhl", "hllh", "hhll", "llhh", "lhhl", "hhlh",
        "lhhh", "hlhh", "hhhl", "hhhh", "????", "????", "????", "????",
        // 2550 ═ ║ ╒ ╓ ╔ ╕ ╖ ╗ ╘ ╙ ╚ ╛ ╜ ╝ ╞ ╟
        ".d.d", "d.d.", ".dl.", ".ld.", ".dd.", "..ld", "..dl", "..dd",
        "ld..", "dl..", "dd..", "l..d", "d..l", "d..d", "ldl.", "dld.",
        // 2560 ╠ ╡ ╢ ╣ ╤ ╥ ╦ ╧ ╨ ╩ ╪ ╫ ╬ ╭ ╮ ╯
        "ddd.", "l.ld", "d.dl", "d.dd", ".dld", ".ldl", ".ddd", "ld.d",
        "dl.l", "dd.d", "ldld", "dldl", "dddd", "????", "????", "????",
        // 2570 ╰ ╱ ╲ ╳ ╴ ╵ ╶ ╷ ╸ ╹ ╺ ╻ ╼ ╽ ╾ ╿
        "????", "????", "????", "????", "...l", "l...", ".l..", "..l.",
        "...h", "h...", ".h..", "..h.", ".h.l", "l.h.", ".l.h", "h.l.",
    ]

    /// ┄ ┅ ┆ ┇ ┈ ┉ ┊ ┋, then ╌ ╍ ╎ ╏.
    static let dashes: [Shape] = [
        .dashed(.horizontal, .light, count: 3), .dashed(.horizontal, .heavy, count: 3),
        .dashed(.vertical, .light, count: 3), .dashed(.vertical, .heavy, count: 3),
        .dashed(.horizontal, .light, count: 4), .dashed(.horizontal, .heavy, count: 4),
        .dashed(.vertical, .light, count: 4), .dashed(.vertical, .heavy, count: 4),
        .dashed(.horizontal, .light, count: 2), .dashed(.horizontal, .heavy, count: 2),
        .dashed(.vertical, .light, count: 2), .dashed(.vertical, .heavy, count: 2),
    ]

    /// U+2580 to U+259F.
    static let blocks: [Shape] = {
        func block(_ rects: Eighths...) -> Shape { .blocks(rects, opacity: 1) }
        let upperLeft = Eighths(0, 0, 4, 4)
        let upperRight = Eighths(4, 0, 8, 4)
        let lowerLeft = Eighths(0, 4, 4, 8)
        let lowerRight = Eighths(4, 4, 8, 8)
        return [
            block(Eighths(0, 0, 8, 4)),  // ▀
            block(Eighths(0, 7, 8, 8)), block(Eighths(0, 6, 8, 8)), block(Eighths(0, 5, 8, 8)),  // ▁ ▂ ▃
            block(Eighths(0, 4, 8, 8)), block(Eighths(0, 3, 8, 8)), block(Eighths(0, 2, 8, 8)),  // ▄ ▅ ▆
            block(Eighths(0, 1, 8, 8)), block(Eighths(0, 0, 8, 8)),  // ▇ █
            block(Eighths(0, 0, 7, 8)), block(Eighths(0, 0, 6, 8)), block(Eighths(0, 0, 5, 8)),  // ▉ ▊ ▋
            block(Eighths(0, 0, 4, 8)), block(Eighths(0, 0, 3, 8)), block(Eighths(0, 0, 2, 8)),  // ▌ ▍ ▎
            block(Eighths(0, 0, 1, 8)), block(Eighths(4, 0, 8, 8)),  // ▏ ▐
            .blocks([Eighths(0, 0, 8, 8)], opacity: 0.25),  // ░
            .blocks([Eighths(0, 0, 8, 8)], opacity: 0.5),  // ▒
            .blocks([Eighths(0, 0, 8, 8)], opacity: 0.75),  // ▓
            block(Eighths(0, 0, 8, 1)), block(Eighths(7, 0, 8, 8)),  // ▔ ▕
            block(lowerLeft), block(lowerRight), block(upperLeft),  // ▖ ▗ ▘
            block(upperLeft, lowerLeft, lowerRight), block(upperLeft, lowerRight),  // ▙ ▚
            block(upperLeft, upperRight, lowerLeft), block(upperLeft, upperRight, lowerRight),  // ▛ ▜
            block(upperRight), block(upperRight, lowerLeft), block(upperRight, lowerLeft, lowerRight),  // ▝ ▞ ▟
        ]
    }()

    static func arms(_ code: String) -> Arms? {
        let weights: [Weight?] = code.map {
            switch $0 {
            case ".": Weight.none
            case "l": .light
            case "h": .heavy
            case "d": .double
            default: nil
            }
        }
        guard weights.count == 4, let up = weights[0], let right = weights[1], let down = weights[2], let left = weights[3]
        else { return nil }
        return Arms(up: up, right: right, down: down, left: left)
    }
}

/// The places of the strokes in one cell, in whole pixels, so that every
/// cell of a row puts a horizontal line at the same height and every cell of
/// a column puts a vertical line at the same place. It follows Ghostty's
/// `box.zig`, so the joins of light, heavy and double lines match Ghostty's.
private struct Layout {
    let width: Double
    let height: Double
    let light: Double
    let heavy: Double

    init(width: Double, height: Double) {
        self.width = width
        self.height = height
        light = BoxDrawing.lightWidth(cellWidth: width)
        heavy = light * 2
    }

    // The top of a horizontal stroke, and the left of a vertical one.
    var hLightTop: Double { ((height - light) / 2).rounded(.down) }
    var hLightBottom: Double { hLightTop + light }
    var hHeavyTop: Double { ((height - heavy) / 2).rounded(.down) }
    var hHeavyBottom: Double { hHeavyTop + heavy }
    var hDoubleTop: Double { hLightTop - light }
    var hDoubleBottom: Double { hLightBottom + light }
    var vLightLeft: Double { ((width - light) / 2).rounded(.down) }
    var vLightRight: Double { vLightLeft + light }
    var vHeavyLeft: Double { ((width - heavy) / 2).rounded(.down) }
    var vHeavyRight: Double { vHeavyLeft + heavy }
    var vDoubleLeft: Double { vLightLeft - light }
    var vDoubleRight: Double { vLightRight + light }

    private func box(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> BoxDrawing.Piece {
        .fill(BoxDrawing.Rect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top)), opacity: 1)
    }

    func rect(_ eighths: BoxDrawing.Eighths) -> BoxDrawing.Rect {
        func x(_ value: Int) -> Double { (Double(value) * width / 8).rounded() }
        func y(_ value: Int) -> Double { (Double(value) * height / 8).rounded() }
        return BoxDrawing.Rect(
            x: x(eighths.left), y: y(eighths.top), width: x(eighths.right) - x(eighths.left),
            height: y(eighths.bottom) - y(eighths.top))
    }

    func lines(_ arms: BoxDrawing.Arms) -> [BoxDrawing.Piece] {
        let (up, right, down, left) = (arms.up, arms.right, arms.down, arms.left)
        // Where the vertical arms stop at the horizontal ones, and back.
        let upBottom =
            if left == .heavy || right == .heavy { hHeavyBottom } else if left != right || down == up {
                left == .double || right == .double ? hDoubleBottom : hLightBottom
            } else if left == .none && right == .none { hLightBottom } else { hLightTop }
        let downTop =
            if left == .heavy || right == .heavy { hHeavyTop } else if left != right || up == down {
                left == .double || right == .double ? hDoubleTop : hLightTop
            } else if left == .none && right == .none { hLightTop } else { hLightBottom }
        let leftRight =
            if up == .heavy || down == .heavy { vHeavyRight } else if up != down || left == right {
                up == .double || down == .double ? vDoubleRight : vLightRight
            } else if up == .none && down == .none { vLightRight } else { vLightLeft }
        let rightLeft =
            if up == .heavy || down == .heavy { vHeavyLeft } else if up != down || right == left {
                up == .double || down == .double ? vDoubleLeft : vLightLeft
            } else if up == .none && down == .none { vLightLeft } else { vLightRight }

        var pieces: [BoxDrawing.Piece] = []
        switch up {
        case .none: break
        case .light: pieces.append(box(vLightLeft, 0, vLightRight, upBottom))
        case .heavy: pieces.append(box(vHeavyLeft, 0, vHeavyRight, upBottom))
        case .double:
            pieces.append(box(vDoubleLeft, 0, vLightLeft, left == .double ? hLightTop : upBottom))
            pieces.append(box(vLightRight, 0, vDoubleRight, right == .double ? hLightTop : upBottom))
        }
        switch right {
        case .none: break
        case .light: pieces.append(box(rightLeft, hLightTop, width, hLightBottom))
        case .heavy: pieces.append(box(rightLeft, hHeavyTop, width, hHeavyBottom))
        case .double:
            pieces.append(box(up == .double ? vLightRight : rightLeft, hDoubleTop, width, hLightTop))
            pieces.append(box(down == .double ? vLightRight : rightLeft, hLightBottom, width, hDoubleBottom))
        }
        switch down {
        case .none: break
        case .light: pieces.append(box(vLightLeft, downTop, vLightRight, height))
        case .heavy: pieces.append(box(vHeavyLeft, downTop, vHeavyRight, height))
        case .double:
            pieces.append(box(vDoubleLeft, left == .double ? hLightBottom : downTop, vLightLeft, height))
            pieces.append(box(vLightRight, right == .double ? hLightBottom : downTop, vDoubleRight, height))
        }
        switch left {
        case .none: break
        case .light: pieces.append(box(0, hLightTop, leftRight, hLightBottom))
        case .heavy: pieces.append(box(0, hHeavyTop, leftRight, hHeavyBottom))
        case .double:
            pieces.append(box(0, hDoubleTop, up == .double ? vLightLeft : leftRight, hLightTop))
            pieces.append(box(0, hLightBottom, down == .double ? vLightLeft : leftRight, hDoubleBottom))
        }
        return pieces
    }

    /// `count` dashes, each in the middle of its own equal part of the cell,
    /// so the gaps stay even from one cell to the next.
    func dashed(_ axis: BoxDrawing.Axis, _ weight: BoxDrawing.Weight, count: Int) -> [BoxDrawing.Piece] {
        let length = axis == .horizontal ? width : height
        let thick = weight == .heavy ? heavy : light
        let gap = max(1, (length / Double(count) / 3).rounded())
        return (0..<count).map { index in
            let start = (Double(index) * length / Double(count)).rounded()
            let end = (Double(index + 1) * length / Double(count)).rounded()
            let from = start + (gap / 2).rounded(.down)
            let to = end - (gap / 2).rounded(.up)
            return axis == .horizontal
                ? box(from, weight == .heavy ? hHeavyTop : hLightTop, to, (weight == .heavy ? hHeavyTop : hLightTop) + thick)
                : box(weight == .heavy ? vHeavyLeft : vLightLeft, from, (weight == .heavy ? vHeavyLeft : vLightLeft) + thick, to)
        }
    }

    /// A light line from the middle of two edges, round at the centre, on
    /// the same centre lines as the straight light lines.
    func rounded(_ corner: BoxDrawing.Corner) -> BoxDrawing.Piece {
        let centerX = vLightLeft + light / 2
        let centerY = hLightTop + light / 2
        let radius = min(width, height) / 2
        // A quarter circle as a cubic curve.
        let handle = radius * 0.552
        let (dx, dy): (Double, Double) =
            switch corner {
            case .downRight: (1, 1)
            case .downLeft: (-1, 1)
            case .upLeft: (-1, -1)
            case .upRight: (1, -1)
            }
        let edgeX = dx > 0 ? width : 0
        let edgeY = dy > 0 ? height : 0
        typealias P = BoxDrawing.Point
        return .stroke(
            [
                .move(P(edgeX, centerY)),
                .line(P(centerX + dx * radius, centerY)),
                .curve(
                    P(centerX + dx * (radius - handle), centerY), P(centerX, centerY + dy * (radius - handle)),
                    P(centerX, centerY + dy * radius)),
                .line(P(centerX, edgeY)),
            ], width: light)
    }

    /// Lines from corner to corner, a little past them, so that the clip to
    /// the cell leaves no gap at the corners.
    func diagonal(rising: Bool, falling: Bool) -> [BoxDrawing.Piece] {
        typealias P = BoxDrawing.Point
        let overX = width / height * light
        let overY = height / width * light
        var pieces: [BoxDrawing.Piece] = []
        if rising {
            pieces.append(.stroke([.move(P(-overX, height + overY)), .line(P(width + overX, -overY))], width: light))
        }
        if falling {
            pieces.append(.stroke([.move(P(-overX, -overY)), .line(P(width + overX, height + overY))], width: light))
        }
        return pieces
    }

    func triangle(pointsRight: Bool, solid: Bool) -> BoxDrawing.Piece {
        typealias P = BoxDrawing.Point
        let base = pointsRight ? 0 : width
        let tip = pointsRight ? width : 0
        if solid { return .polygon([P(base, 0), P(tip, height / 2), P(base, height)]) }
        // The arms go on past the top and the bottom, so that the clip to the
        // cell, not their slanted flat ends, cuts them there.
        let overX = (base - tip) * light / (height / 2)
        return .stroke(
            [.move(P(base + overX, -light)), .line(P(tip, height / 2)), .line(P(base + overX, height + light))], width: light)
    }

    /// Half an ellipse from the flat edge of the cell to the other edge:
    /// the whole cell's height and width when solid; a thin arc lies inside
    /// by half its width, so the clip to the cell does not thin its ends.
    func halfCircle(roundRight: Bool, solid: Bool) -> BoxDrawing.Piece {
        typealias P = BoxDrawing.Point
        let inside = solid ? 0 : light / 2
        let flat = roundRight ? 0 : width
        let direction: Double = roundRight ? 1 : -1
        let radiusX = width - inside
        let radiusY = height / 2 - inside
        let middle = height / 2
        // Each quarter of the ellipse as a cubic curve.
        let handleX = radiusX * 0.552
        let handleY = radiusY * 0.552
        let steps: [BoxDrawing.Step] = [
            .move(P(flat, middle - radiusY)),
            .curve(
                P(flat + direction * handleX, middle - radiusY), P(flat + direction * radiusX, middle - handleY),
                P(flat + direction * radiusX, middle)),
            .curve(
                P(flat + direction * radiusX, middle + handleY), P(flat + direction * handleX, middle + radiusY),
                P(flat, middle + radiusY)),
        ]
        return solid ? .path(steps) : .stroke(steps, width: light)
    }
}
