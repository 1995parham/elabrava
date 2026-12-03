import Testing

@testable import ElabravaCore

@Suite struct DecorationGeometryTests {
    let metrics = Decoration.Metrics(
        width: 16, height: 34, baseline: 26, underline: 2, strikethrough: 6, overline: 22, thickness: 2)

    private func rects(_ pieces: [Decoration.Piece]) -> [BoxDrawing.Rect] {
        pieces.compactMap { if case .fill(let rect, _) = $0 { rect } else { nil } }
    }

    @Test func aSingleUnderlineSpansTheCellBelowTheBaseline() {
        #expect(rects(Decoration.underline(.single, metrics)) == [.init(x: 0, y: 28, width: 16, height: 2)])
        #expect(Decoration.underline(.none, metrics).isEmpty)
    }

    @Test func aDoubleUnderlineIsTwoLinesInsideTheCell() {
        let lines = rects(Decoration.underline(.double, metrics))
        #expect(lines.map(\.y) == [28, 32])
        // Near the bottom of a short cell, the lines move up to stay inside.
        var low = metrics
        low.underline = 6
        #expect(rects(Decoration.underline(.double, low)).allSatisfy { $0.y + $0.height <= 34 })
    }

    @Test func dotsAndDashesStayInTheCell() {
        let dots = rects(Decoration.underline(.dotted, metrics))
        #expect(dots.count == 4)
        #expect(dots.allSatisfy { $0.width == 2 && $0.x + $0.width <= 16 })
        let dashes = rects(Decoration.underline(.dashed, metrics))
        #expect(dashes.count == 2)
        #expect(dashes[0].x > 0 && dashes[1].x + dashes[1].width < 16)
    }

    @Test func aCurlyUnderlineEndsWhereTheNextCellStarts() {
        guard case .stroke(let steps, let width) = Decoration.underline(.curly, metrics).first,
            case .move(let start) = steps.first, case .curve(_, _, let end) = steps.last
        else {
            Issue.record("a curly underline is one stroke")
            return
        }
        #expect(start.x == 0 && end.x == 16 && start.y == end.y)
        #expect(width == 2)
    }

    @Test func strikethroughAndOverline() {
        #expect(Decoration.strikethrough(metrics) == .fill(.init(x: 0, y: 19, width: 16, height: 2), opacity: 1))
        #expect(Decoration.overline(metrics) == .fill(.init(x: 0, y: 2, width: 16, height: 2), opacity: 1))
        // A font that reaches the cell's top keeps its overline inside.
        var tall = metrics
        tall.overline = 30
        #expect(Decoration.overline(tall) == .fill(.init(x: 0, y: 0, width: 16, height: 2), opacity: 1))
    }

    @Test func aCellGivesItsLinesWithTheirColours() {
        var cell = Cell(text: "x", foreground: RGB(red: 1, green: 2, blue: 3), background: nil, bold: false, italic: false)
        #expect(Decoration.pieces(cell, metrics).isEmpty)
        cell.underline = .double
        cell.strikethrough = true
        cell.overline = true
        #expect(Decoration.pieces(cell, metrics).map(\.underlineColor) == [true, true, false, false])
    }
}
