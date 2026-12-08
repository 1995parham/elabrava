import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// Where the cells of a right-to-left run show, from the carets of the
/// line Core Text shaped with the fonts the app carries: the pointer, the
/// selection and the cursor follow the letters. No window, no shell.
@MainActor @Suite struct TerminalViewRightToLeftTests {
    init() { TerminalFonts.register() }

    /// A view of 20 by 3 cells with `text` written to it, drawn once into a
    /// bitmap, as the person sees it before a click.
    private func view(_ text: String) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 20 * view.cell.width + 2 * padding, height: 3 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return view
    }

    /// The layout of the first right-to-left run of row 0.
    private func layout(_ view: TerminalView) throws -> Bidi.Layout {
        let screen = view.terminal.screen()
        let row = screen.rows[0]
        return try #require(view.layouts(row, runs: Bidi.runs(row.map(\.text)), on: screen.background).first)
    }

    /// The edges, left to right, touch and stay inside the run's columns.
    private func expectTiled(_ layout: Bidi.Layout) {
        let spans = layout.edges.map(\.span).sorted { $0.lowerBound < $1.lowerBound }
        for (left, right) in zip(spans, spans.dropFirst()) {
            #expect(abs(left.upperBound - right.lowerBound) < 1e-6, "\(spans)")
        }
        #expect(spans.allSatisfy { $0.upperBound > $0.lowerBound })
        #expect(spans.first!.lowerBound > Double(layout.run.columns.lowerBound) - 1e-6)
        #expect(abs(spans.last!.upperBound - Double(layout.run.columns.upperBound)) < 1e-6)
    }

    @Test func latinDigitsInPersianTextShowLeftToRight() throws {
        // "سال 1403 است": the digits (columns 4 to 7) are drawn left to
        // right in the run, "1" left of "3", and narrower than a cell.
        let view = view("سال 1403 است")
        let shown = try layout(view)
        #expect(shown.run.columns == 0..<12)
        expectTiled(shown)
        #expect(shown.edge(of: 4).left < shown.edge(of: 7).left)
        #expect(shown.edge(of: 4).leading < shown.edge(of: 4).trailing)
        #expect(shown.edge(of: 0).leading > shown.edge(of: 0).trailing)
    }

    @Test func aDragOverDigitsSelectsTheDigitsUnderThePointer() throws {
        // The mirror took the screen's "1" for the program's "3".
        let view = view("سال 1403 است")
        let shown = try layout(view)
        let one = shown.edge(of: 4)
        let four = shown.edge(of: 5)
        view.terminal.pressSelection(at: GridLocation(x: one.left + 0.1 * (one.right - one.left), y: 0.5), time: 0, interval: 0.5)
        view.terminal.dragSelection(to: GridLocation(x: four.right - 0.1 * (four.right - four.left), y: 0.5))
        view.terminal.releaseSelection(at: GridLocation(x: four.right - 0.1 * (four.right - four.left), y: 0.5))
        #expect(view.terminal.selectedText == "14")
        // The highlight is one piece over the two digits.
        let screen = view.terminal.screen()
        let selected = try #require(screen.selected[0])
        let parts = Bidi.visualSpans(selected, in: Bidi.runs(screen.rows[0].map(\.text)), layouts: [shown])
        #expect(parts == [one.left..<four.right])
    }

    @Test func aMouseReportGoesToTheLetterUnderThePointer() throws {
        let view = view("سال 1403 است\u{1b}[?1000h\u{1b}[?1006h")
        let shown = try layout(view)
        let one = shown.edge(of: 4)
        let click = view.terminal.mouse(.press, button: .left, at: GridLocation(x: (one.left + one.right) / 2, y: 0.5))
        #expect(String(decoding: click, as: UTF8.self) == "\u{1b}[<0;5;1M")
    }

    @Test func lamAlefKeepsOneCellForEachLetter() throws {
        // "کلاس": lam and alef are one glyph; Vazir Code puts a caret in
        // its middle, so each letter keeps one cell and the cursor on each
        // half shows on its own half.
        let view = view("کلاس\u{1b}[3D")
        let shown = try layout(view)
        expectTiled(shown)
        for column in 0..<4 {
            let edge = shown.edge(of: column)
            #expect(abs(edge.right - edge.left - 1) < 0.01, "column \(column): \(edge)")
        }
        let lam = try #require(view.cursorSpan(view.terminal.screen())).span
        view.terminal.write("\u{1b}[C")
        let alef = try #require(view.cursorSpan(view.terminal.screen())).span
        #expect(abs(lam.lowerBound - alef.upperBound) < 1e-6)
        #expect(lam == shown.edge(of: 1).span && alef == shown.edge(of: 2).span)
        // A selection of both is one piece two cells wide.
        let both = Bidi.visualSpans(1...2, in: [shown.run], layouts: [shown])
        #expect(both.count == 1 && abs(both[0].upperBound - both[0].lowerBound - 2) < 0.01)
    }

    @Test func eachLamAlefFormKeepsItsCells() throws {
        for text in ["لا", "لأ", "لإ", "لآ", "سلام"] {
            let shown = try layout(view(text))
            expectTiled(shown)
            #expect(shown.edges.count == text.count, "\(text)")
        }
    }

    @Test func aWordWithAZWNJAndPersianDigitsTiles() throws {
        // "می‌روم ۱۴۰۳": the ZWNJ is in the cell of "ی".
        let view = view("می\u{200C}روم ۱۴۰۳ تا")
        let shown = try layout(view)
        expectTiled(shown)
        // Each place goes to its column and back.
        for column in shown.run.columns {
            let edge = shown.edge(of: column)
            for share in [0.1, 0.5, 0.9] {
                let x = edge.leading + share * (edge.trailing - edge.leading)
                let back = Bidi.logicalX(x, in: [shown.run], layouts: [shown])
                #expect(abs(back - (Double(column) + share)) < 1e-6, "column \(column) at \(share)")
            }
        }
    }

    @Test func thePointerFollowsTheDrawnRowOnly() throws {
        // Before a drawing the pointer takes the mirror; after it, the
        // drawn line. Text written since the drawing is mirrored again.
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        view.terminal.write("سال 1403 است")
        #expect(view.drawnLayouts(row: 0, texts: (0..<view.terminal.columns).map { _ in "" }).isEmpty)
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let texts = view.terminal.screen().rows[0].map(\.text)
        #expect(view.drawnLayouts(row: 0, texts: texts).count == 1)
        view.terminal.write("\r\u{1b}[Kسلام")
        #expect(view.drawnLayouts(row: 0, texts: view.terminal.screen().rows[0].map(\.text)).isEmpty)
    }
}
