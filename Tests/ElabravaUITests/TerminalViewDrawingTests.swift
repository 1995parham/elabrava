import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// What the view draws, read back from a bitmap: no window, no shell.
@MainActor @Suite struct TerminalViewDrawingTests {
    init() { TerminalFonts.register() }

    /// The columns of the view's pixels, in points from the grid's left
    /// edge, that differ from the background after `text` is written.
    private func inked(_ text: String) -> (columns: ClosedRange<Double>?, cell: Double) {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 10 * view.cell.width + 2 * padding, height: 2 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let background = rep.colorAt(x: 0, y: 0)!
        let scale = Double(rep.pixelsWide) / Double(view.bounds.width)
        var first: Int?
        var last: Int?
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                let color = rep.colorAt(x: x, y: y)!
                let difference =
                    abs(color.redComponent - background.redComponent) + abs(color.greenComponent - background.greenComponent)
                    + abs(color.blueComponent - background.blueComponent)
                if difference > 0.3 {
                    first = first ?? x
                    last = x
                    break
                }
            }
        }
        guard let first, let last else { return (nil, Double(view.cell.width)) }
        let left = Double(padding)
        return ((Double(first) / scale - left)...(Double(last + 1) / scale - left), Double(view.cell.width))
    }

    @Test func anIconStaysInItsCell() {
        let (columns, cell) = inked("\u{F121}")
        let ink = try! #require(columns)
        #expect(ink.lowerBound >= -0.5 && ink.upperBound <= cell + 0.5, "\(ink) for a cell of \(cell)")
        #expect(ink.upperBound - ink.lowerBound > cell / 2, "the icon is drawn, not a blank")
    }

    @Test func aSupplementaryIconStaysInItsCell() {
        // nf-md-account, in plane 15.
        let (columns, cell) = inked("\u{F0004}")
        let ink = try! #require(columns)
        #expect(ink.lowerBound >= -0.5 && ink.upperBound <= cell + 0.5, "\(ink) for a cell of \(cell)")
    }
}
