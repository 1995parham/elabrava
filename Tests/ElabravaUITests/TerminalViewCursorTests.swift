import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// The block cursor, drawn into a bitmap: no window, no window server, no
/// shell. Set `ELABRAVA_TEST_PICTURES` to a folder to keep the pictures.
@MainActor @Suite struct TerminalViewCursorTests {
    init() { TerminalFonts.register() }

    /// A view of 20 by 3 cells with `text` written to it.
    private func view(_ text: String) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 20 * view.cell.width + 2 * padding, height: 3 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        return view
    }

    /// A picture with the cursor of the key window, or with none: the off
    /// half of its blink, since a window behind shows a hollow one.
    private func picture(_ view: TerminalView, cursor: Bool, name: String) -> NSBitmapImageRep {
        view.drawsCursor = true
        view.cursorBlink.on = cursor
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["ELABRAVA_TEST_PICTURES"], !folder.isEmpty {
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return bitmap
    }

    /// The pixels of one cell of row 0, as (red, green, blue) in 0...1.
    private func pixels(_ bitmap: NSBitmapImageRep, _ view: TerminalView, column: Int) -> [[Double]] {
        pixels(bitmap, view, from: Double(column))
    }

    /// The pixels of one cell's width of row 0 from `x`, in cells: where a
    /// letter of a right-to-left run shows, which may be off the grid's
    /// columns by a fraction of a cell (`TerminalView.cursorSpan`).
    private func pixels(_ bitmap: NSBitmapImageRep, _ view: TerminalView, from x: Double) -> [[Double]] {
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let padding = CGFloat(Settings.standard.padding)
        let left = Int(((padding + CGFloat(x) * view.cell.width) * scale).rounded(.up))
        let right = Int(((padding + CGFloat(x + 1) * view.cell.width) * scale).rounded(.down))
        let top = Int((padding * scale).rounded(.up))
        let bottom = Int(((padding + view.cell.height) * scale).rounded(.down))
        return (top..<bottom).flatMap { y in
            (left..<right).map { x in
                let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
            }
        }
    }

    /// The width in pixels of a cell as `pixels` reads it.
    private func cellPixels(_ bitmap: NSBitmapImageRep, _ view: TerminalView, from x: Double) -> Int {
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let padding = CGFloat(Settings.standard.padding)
        let left = Int(((padding + CGFloat(x) * view.cell.width) * scale).rounded(.up))
        let right = Int(((padding + CGFloat(x + 1) * view.cell.width) * scale).rounded(.down))
        return right - left
    }

    private func distance(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }

    @Test func aPersianLetterUnderTheCursorIsDrawnInTheBackgroundColourWithItsJoinedShape() throws {
        // The cursor goes back three cells, onto "ن" (column 6), which
        // shows mirrored at column 2.
        let view = view("سلام دنیا\u{1b}[3D")
        #expect(view.terminal.screen().cursor?.column == 6)
        let plain = picture(view, cursor: false, name: "rtl-cursor-off")
        let withCursor = picture(view, cursor: true, name: "rtl-cursor-on")
        // The space is narrower than a cell, so the letters sit a fraction
        // of a cell right of the columns; the cursor sits on its letter.
        let shown = try #require(view.cursorSpan(view.terminal.screen())).span
        #expect(abs(shown.lowerBound - 2) < 0.1 && abs(shown.upperBound - shown.lowerBound - 1) < 0.01)

        let background = try #require(pixels(plain, view, column: 15).first)
        let letter = pixels(plain, view, from: shown.lowerBound)
        let underCursor = pixels(withCursor, view, from: shown.lowerBound)
        // The cell's top left corner is above the letter: the cursor's colour.
        let block = try #require(underCursor.first)
        #expect(distance(block, background) > 0.3)

        // The letter's ink in the plain picture is where the cursor picture
        // has the background colour: the same joined shape, drawn again.
        // Each is measured as a share of the way from the paper to the ink.
        let text = try #require(letter.max { distance($0, background) < distance($1, background) })
        let ink = letter.map { distance($0, background) / distance(text, background) > 0.5 }
        let drawnAgain = underCursor.map { distance($0, block) / distance(background, block) > 0.5 }
        let inked = ink.filter { $0 }.count
        #expect(inked > 10)
        // The same shape at the same place: more than half of the ink is
        // drawn again, little is drawn outside it, and the ink's middle does
        // not move. Single edge pixels are not compared: dark text on the
        // cursor is smoothed differently from light text on the background,
        // and at this size the edges are most of the letter (macOS 26 on CI
        // kept 12 of 22 ink pixels, 2026-12-03).
        let kept = zip(ink, drawnAgain).filter { $0 && $1 }.count
        let extra = zip(ink, drawnAgain).filter { !$0 && $1 }.count
        #expect(Double(kept) > 0.5 * Double(inked), "\(kept) of \(inked) ink pixels drawn again")
        #expect(Double(extra) < 0.5 * Double(inked), "\(extra) pixels drawn outside \(inked) of ink")
        let width = cellPixels(plain, view, from: shown.lowerBound)
        func middle(_ marks: [Bool]) -> Double {
            let columns = marks.indices.filter { marks[$0] }.map { Double($0 % width) }
            return columns.reduce(0, +) / Double(max(1, columns.count))
        }
        #expect(abs(middle(ink) - middle(drawnAgain)) < 0.2 * Double(width))

        // Column 6 on screen, where the program put the cursor, has no block.
        #expect(pixels(withCursor, view, column: 6) == pixels(plain, view, column: 6))
    }

    @Test func composedTextAndTheInputMethodWindowGoWhereTheCursorShows() {
        // The cursor is on "ن" (column 6), which shows at column 2: a dead
        // key's text and the input method's window go there too.
        let view = view("سلام دنیا\u{1b}[3D")
        let plain = picture(view, cursor: false, name: "rtl-marked-off")
        view.setMarkedText(
            "´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let composing = picture(view, cursor: false, name: "rtl-marked-on")
        #expect(pixels(composing, view, column: 2) != pixels(plain, view, column: 2))
        #expect(pixels(composing, view, column: 6) == pixels(plain, view, column: 6))

        let rect = view.firstRect(forCharacterRange: NSRange(location: 0, length: 1), actualRange: nil)
        let shown = view.cursorSpan(view.terminal.screen())?.span ?? 0..<0
        #expect(abs(shown.lowerBound - 2) < 0.1)
        #expect(rect.minX == view.gridOrigin.x + CGFloat(shown.lowerBound) * view.cell.width)
        #expect(rect.minY == view.gridOrigin.y)
    }

    @Test func aLatinLetterUnderTheCursorStaysInItsColumn() throws {
        let view = view("hello\u{1b}[3D")
        let plain = picture(view, cursor: false, name: "ltr-cursor-off")
        let withCursor = picture(view, cursor: true, name: "ltr-cursor-on")
        let background = try #require(pixels(plain, view, column: 15).first)
        let underCursor = pixels(withCursor, view, column: 2)
        let block = try #require(underCursor.first)
        #expect(distance(block, background) > 0.3)
        #expect(underCursor.contains { distance($0, background) < distance($0, block) })
        #expect(pixels(withCursor, view, column: 3) == pixels(plain, view, column: 3))
    }

    @Test func theCursorTakesTheColourAProgramSets() throws {
        let view = view("hello\u{1b}]12;#ff0000\u{1b}\\\u{1b}[3D")
        let red = picture(view, cursor: true, name: "osc12-cursor-red")
        // The block's corner is above the letter: mostly red, a quarter of
        // the night sea under it. Not pixel-exact: CI draws at scale 1.
        let corner = try #require(pixels(red, view, column: 2).first)
        #expect(corner[0] > 0.6 && corner[1] < 0.2 && corner[2] < 0.3, "\(corner)")
        // The bar is red too.
        view.terminal.write("\u{1b}[6 q")
        let bar = picture(view, cursor: true, name: "osc12-bar-red")
        #expect(pixels(bar, view, column: 2).contains { $0[0] > 0.8 && $0[1] < 0.2 && $0[2] < 0.2 })

        // OSC 112 gives the theme's colour back.
        view.terminal.write("\u{1b}[2 q\u{1b}]112\u{1b}\\")
        let theme = picture(view, cursor: true, name: "osc12-cursor-reset")
        let back = try #require(pixels(theme, view, column: 2).first)
        // The orange of Costa Brava Night has green; the red has none.
        #expect(back[0] > 0.6 && back[1] > 0.4, "\(back)")
    }

    @Test func aLetterUnderADarkCursorIsDrawnInWhite() throws {
        // A cursor close to the night sea: the letter in the sea's colour
        // would not show, so it is white.
        let view = view("hello\u{1b}]12;#102030\u{1b}\\\u{1b}[3D")
        let withCursor = picture(view, cursor: true, name: "osc12-cursor-dark")
        #expect(pixels(withCursor, view, column: 2).contains { $0.allSatisfy { $0 > 0.8 } })
    }
}
