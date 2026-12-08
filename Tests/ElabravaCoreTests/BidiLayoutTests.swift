import Foundation
import Testing

@testable import ElabravaCore

/// The cells of a right-to-left run where its shaped line shows them
/// (`Bidi.Layout`). The carets here are Core Text's for Vazir Code and
/// JetBrains Mono at 14 points, in a cell of 9 points (2026-12-08).
@Suite struct BidiLayoutTests {
    func cells(_ text: String) -> [String] { text.map(String.init) }

    /// The carets of a line where each character is one advance wide and
    /// right to left, as Core Text gives them, left to right.
    func carets(_ advances: [Double]) -> [Bidi.Caret] {
        var x = advances.reduce(0, +)
        var result: [Bidi.Caret] = []
        for (index, advance) in advances.enumerated() {
            result.append(Bidi.Caret(index: index, offset: x, leading: true))
            x -= advance
            result.append(Bidi.Caret(index: index, offset: x, leading: false))
        }
        return result
    }

    func layout(_ run: Bidi.Run, units: [Int], carets: [Bidi.Caret], width: Double) -> Bidi.Layout {
        let placement = Bidi.placement(width: width, columns: run.columns.count, cellWidth: 9)
        return Bidi.Layout(run: run, edges: Bidi.edges(units: units, carets: carets, placement: placement, cellWidth: 9))
    }

    @Test func aLineOfOneCellPerLetterIsTheMirror() {
        // "echo سلام دنیا!" with every letter 9 points wide.
        let runs = Bidi.runs(cells("echo سلام دنیا!"))
        let run = runs[1]
        let exact = layout(run, units: Array(repeating: 1, count: 9), carets: carets(Array(repeating: 9, count: 9)), width: 81)
        #expect(exact == Bidi.Layout(mirrored: run))
        for x in stride(from: 0.0, to: 15, by: 0.125) {
            #expect(Bidi.logicalX(x, in: runs, layouts: [exact]) == Bidi.logicalX(x, in: runs), "\(x)")
        }
        #expect(Bidi.logicalX(12.75, in: runs, layouts: [exact]) == 6.25)
        #expect(Bidi.span(of: 5, in: runs, layouts: [exact]) == 13..<14)
        #expect(Bidi.span(of: 2, in: runs, layouts: [exact]) == 2..<3)
        #expect(Bidi.visualSpans(3...6, in: runs, layouts: [exact]) == [3..<5, 12..<14])
        #expect(Bidi.visualSpans(0...14, in: runs, layouts: [exact]) == [0..<15])
    }

    @Test func aNarrowSpaceMovesTheCellsLeftOfIt() {
        // "سلام دنیا": the space is 8.4 points, so the line is 80.4 points,
        // within 1% of its 81, and drawn right-aligned: the letters left of
        // the space sit 0.6 points (a fifteenth of a cell) right of their columns.
        let run = Bidi.Run(columns: 0..<9, rightToLeft: true)
        let advances = [9, 9, 9, 9, 8.4, 9, 9, 9, 9]
        let shown = layout(run, units: Array(repeating: 1, count: 9), carets: carets(advances), width: 80.4)
        #expect(shown.edge(of: 0) == Bidi.Edge(leading: 9, trailing: 8))
        #expect(abs(shown.edge(of: 4).left - 4 - 0.6 / 9) < 1e-9)
        // "ن" (column 6) shows from 2 and a fifteenth.
        #expect(abs(shown.edge(of: 6).left - (2 + 0.6 / 9)) < 1e-9)
        #expect(abs(shown.edge(of: 6).right - (3 + 0.6 / 9)) < 1e-9)
        // The sliver left of the line belongs to the last letter.
        #expect(Bidi.logicalX(0.01, in: [run], layouts: [shown]) == Double(9).nextDown)
        #expect(abs(Bidi.logicalX(2.5 + 0.6 / 9, in: [run], layouts: [shown]) - 6.5) < 1e-9)
    }

    @Test func aScaledLineSpreadsItsCellsOverTheRun() {
        // "سلا م" in five cells is 44.4 points, more than 1% short of 45: it
        // is scaled from the run's first column. Carets from Core Text.
        let run = Bidi.Run(columns: 0..<5, rightToLeft: true)
        let shown = layout(
            run, units: [1, 1, 1, 1, 1], carets: carets([9, 9, 9, 8.4, 9]), width: 44.4)
        let scale = 45 / 44.4
        #expect(abs(shown.edge(of: 0).right - 5) < 1e-9)
        #expect(abs(shown.edge(of: 4).left) < 1e-9)
        #expect(abs(shown.edge(of: 3).right - shown.edge(of: 3).left - 8.4 * scale / 9) < 1e-9)
        // Each place of the run goes to a column and back.
        for column in 0..<5 {
            for share in [0.1, 0.25, 0.5, 0.75] {
                let edge = shown.edge(of: column)
                let x = edge.leading + share * (edge.trailing - edge.leading)
                #expect(abs(Bidi.logicalX(x, in: [run], layouts: [shown]) - (Double(column) + share)) < 1e-9)
            }
        }
    }

    @Test func lamAlefWithACaretInsideKeepsTwoCells() {
        // "لا" is one glyph 18 points wide; Vazir Code puts a caret in its middle.
        let run = Bidi.Run(columns: 0..<2, rightToLeft: true)
        let shown = layout(run, units: [1, 1], carets: carets([9, 9]), width: 18)
        #expect(shown.edge(of: 0) == Bidi.Edge(leading: 2, trailing: 1))
        #expect(shown.edge(of: 1) == Bidi.Edge(leading: 1, trailing: 0))
    }

    @Test func aLigatureWithNoCaretInsideIsSharedEvenly() {
        // "کلاس": lam and alef make one glyph of 14 points, and a font with
        // no ligature caret gives both letters the glyph's two edges.
        let run = Bidi.Run(columns: 0..<4, rightToLeft: true)
        let all = carets([9, 7, 7, 9])
        // Both letters of the ligature at the glyph's edges, 9 to 23 from the right.
        let ligature = all.map { caret -> Bidi.Caret in
            guard caret.index == 1 || caret.index == 2 else { return caret }
            return Bidi.Caret(index: caret.index, offset: caret.leading ? 23 : 9, leading: caret.leading)
        }
        let shown = layout(run, units: [1, 1, 1, 1], carets: ligature, width: 32)
        let lam = shown.edge(of: 1)
        let alef = shown.edge(of: 2)
        #expect(abs((lam.right - lam.left) - (alef.right - alef.left)) < 1e-9)
        #expect(abs(lam.left - alef.right) < 1e-9)
        #expect(lam.right > alef.right)
        // A selection of both is one piece; of the alef alone, half the glyph.
        #expect(Bidi.visualSpans(1...2, in: [run], layouts: [shown]).count == 1)
        let half = Bidi.visualSpans(2...2, in: [run], layouts: [shown])
        #expect(half.count == 1 && abs((half[0].upperBound - half[0].lowerBound) - (lam.right - lam.left)) < 1e-9)
        // The pointer on the right half of the glyph is on lam, the left half on alef.
        #expect(Int(Bidi.logicalX(lam.left + 0.01, in: [run], layouts: [shown])) == 1)
        #expect(Int(Bidi.logicalX(alef.right - 0.01, in: [run], layouts: [shown])) == 2)
        // A cursor on each half has its own place.
        #expect(Bidi.span(of: 1, in: [run], layouts: [shown]) != Bidi.span(of: 2, in: [run], layouts: [shown]))
    }

    @Test func digitsShowLeftToRightInsideTheRun() {
        // "ب123ب": Core Text draws the digits left to right, so "1" shows
        // left of "3", and the mirror had them the other way round.
        let run = Bidi.Run(columns: 0..<5, rightToLeft: true)
        let carets = [
            Bidi.Caret(index: 4, offset: 0, leading: false), Bidi.Caret(index: 4, offset: 9, leading: true),
            Bidi.Caret(index: 1, offset: 9, leading: true), Bidi.Caret(index: 1, offset: 17.4, leading: false),
            Bidi.Caret(index: 2, offset: 17.4, leading: true), Bidi.Caret(index: 2, offset: 25.8, leading: false),
            Bidi.Caret(index: 3, offset: 25.8, leading: true), Bidi.Caret(index: 3, offset: 34.2, leading: false),
            Bidi.Caret(index: 0, offset: 34.2, leading: false), Bidi.Caret(index: 0, offset: 43.2, leading: true),
        ]
        let shown = layout(run, units: [1, 1, 1, 1, 1], carets: carets, width: 43.2)
        #expect(shown.edge(of: 1).left < shown.edge(of: 3).left)
        #expect(shown.edge(of: 1).leading < shown.edge(of: 1).trailing)
        // The left part of "1" is its start.
        let one = shown.edge(of: 1)
        #expect(abs(Bidi.logicalX(one.left + 0.1 * (one.right - one.left), in: [run], layouts: [shown]) - 1.1) < 1e-9)
    }

    @Test func aLetterWithAZWNJIsOneCell() {
        // "می‌روم": the ZWNJ is in the cell of "ی" and has no caret of its own.
        let run = Bidi.Run(columns: 0..<5, rightToLeft: true)
        let carets = [
            Bidi.Caret(index: 5, offset: 0, leading: false), Bidi.Caret(index: 5, offset: 9, leading: true),
            Bidi.Caret(index: 4, offset: 9, leading: false), Bidi.Caret(index: 4, offset: 18, leading: true),
            Bidi.Caret(index: 3, offset: 18, leading: false), Bidi.Caret(index: 3, offset: 27, leading: true),
            Bidi.Caret(index: 2, offset: 27, leading: false), Bidi.Caret(index: 1, offset: 36, leading: true),
            Bidi.Caret(index: 0, offset: 36, leading: false), Bidi.Caret(index: 0, offset: 45, leading: true),
        ]
        let shown = layout(run, units: [1, 2, 1, 1, 1], carets: carets, width: 45)
        #expect(shown == Bidi.Layout(mirrored: run))
    }

    @Test func aCellWithNoCaretSharesItsNeighbour() {
        let run = Bidi.Run(columns: 0..<3, rightToLeft: true)
        // Column 1 has no caret: it shares column 0's place.
        let carets = [
            Bidi.Caret(index: 2, offset: 0, leading: false), Bidi.Caret(index: 2, offset: 9, leading: true),
            Bidi.Caret(index: 0, offset: 9, leading: false), Bidi.Caret(index: 0, offset: 27, leading: true),
        ]
        let shown = layout(run, units: [1, 1, 1], carets: carets, width: 27)
        #expect(shown == Bidi.Layout(mirrored: run))
        // No caret at all: the mirror.
        #expect(layout(run, units: [1, 1, 1], carets: [], width: 27) == Bidi.Layout(mirrored: run))
    }

    @Test func anIconStartsAtTheLeftEdgeOfItsSpace() {
        // "سل <icon> م": the icon's space is 9 points wide but the spaces
        // around it 8.4, so the line is 52.8 points in 54 and is scaled.
        let run = Bidi.Run(columns: 0..<6, rightToLeft: true)
        let shown = layout(run, units: Array(repeating: 1, count: 6), carets: carets([9, 9, 8.4, 9, 8.4, 9]), width: 52.8)
        let start = Bidi.visualStart(3, width: 1, in: [run], layouts: [shown])
        #expect(start == shown.edge(of: 3).left)
        #expect(abs(start - 2) < 0.1)
        // Without a layout, the mirror's column.
        #expect(Bidi.visualStart(3, width: 1, in: [run]) == 2)
    }

    @Test func aLineIsPlacedInItsCells() {
        #expect(Bidi.placement(width: 80.4, columns: 9, cellWidth: 9) == Bidi.Placement(x: 81 - 80.4, scale: 1))
        #expect(Bidi.placement(width: 36, columns: 4, cellWidth: 9) == Bidi.Placement(x: 0, scale: 1))
        #expect(Bidi.placement(width: 30, columns: 4, cellWidth: 9) == Bidi.Placement(x: 0, scale: 1.2))
    }

    @Test func aMouseReportGoesToTheColumnOfTheLetterUnderThePointer() {
        let terminal = Terminal(columns: 20, rows: 3, settings: .standard)
        terminal.write("سلام\u{1b}[?1000h\u{1b}[?1006h")
        // "سلام" is in columns 0 to 3 and shows mirrored: the click on
        // column 0 of the screen is on "م", the program's column 3.
        let click = terminal.mouse(.press, button: .left, at: GridLocation(x: 0.5, y: 0.5))
        #expect(String(decoding: click, as: UTF8.self) == "\u{1b}[<0;4;1M")
        // A layout from the view moves it: here "م" is two cells wide on screen.
        terminal.runLayouts = { row, texts in
            guard row == 0 else { return [] }
            let run = Bidi.runs(texts)[0]
            let edges = [
                Bidi.Edge(leading: 4, trailing: 3.5), Bidi.Edge(leading: 3.5, trailing: 3),
                Bidi.Edge(leading: 3, trailing: 2), Bidi.Edge(leading: 2, trailing: 0),
            ]
            return [Bidi.Layout(run: run, edges: edges)]
        }
        let moved = terminal.mouse(.press, button: .left, at: GridLocation(x: 1.5, y: 0.5))
        #expect(String(decoding: moved, as: UTF8.self) == "\u{1b}[<0;4;1M")
        let lam = terminal.mouse(.press, button: .left, at: GridLocation(x: 2.5, y: 0.5))
        #expect(String(decoding: lam, as: UTF8.self) == "\u{1b}[<0;3;1M")
    }
}
