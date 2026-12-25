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
        let (box, cell) = ink(text) { color, background in
            abs(color.redComponent - background.redComponent) + abs(color.greenComponent - background.greenComponent)
                + abs(color.blueComponent - background.blueComponent) > 0.3
        }
        return (box.map { $0.minX...$0.maxX }, cell.width)
    }

    /// The box of the view's pixels that `matches` picks after `text` is
    /// written, in points from the grid's top left, and the cell's size.
    private func ink(_ text: String, settings: Settings = .standard, matches: (NSColor, NSColor) -> Bool) -> (
        box: CGRect?, cell: CGSize
    ) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 10 * view.cell.width + 2 * padding, height: 2 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let background = rep.colorAt(x: 0, y: 0)!
        let scale = Double(rep.pixelsWide) / Double(view.bounds.width)
        var xs: ClosedRange<Int>?
        var ys: ClosedRange<Int>?
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh where matches(rep.colorAt(x: x, y: y)!, background) {
                xs = min(xs?.lowerBound ?? x, x)...max(xs?.upperBound ?? x, x)
                ys = min(ys?.lowerBound ?? y, y)...max(ys?.upperBound ?? y, y)
            }
        }
        guard let xs, let ys else { return (nil, view.cell) }
        let box = CGRect(
            x: Double(xs.lowerBound) / scale - Double(padding), y: Double(ys.lowerBound) / scale - Double(padding),
            width: Double(xs.count) / scale, height: Double(ys.count) / scale)
        return (box, view.cell)
    }

    /// The box of the pixels that differ from the background after `text`
    /// is written with the `[font]` lines of `font`.
    private func inkBox(_ text: String, font: String) -> (box: CGRect?, cell: CGSize) {
        ink(text, settings: Settings(config: ConfigFile(text: "[font]\n" + font))) { color, background in
            abs(color.redComponent - background.redComponent) + abs(color.greenComponent - background.greenComponent)
                + abs(color.blueComponent - background.blueComponent) > 0.3
        }
    }

    @Test func aTallerLineMovesTheTextDownByHalfOfWhatItAdds() throws {
        let plain = inkBox("M", font: "family = \"Maple Mono\"\n")
        let tall = inkBox("M", font: "family = \"Maple Mono\"\nline_height = 1.5\n")
        let (low, high) = (try #require(plain.box), try #require(tall.box))
        #expect(tall.cell.height > plain.cell.height)
        // In whole device pixels; a view with no window has two to the point.
        let inset = (tall.cell.height - plain.cell.height).rounded(.down) / 2
        #expect(abs(high.minY - low.minY - inset) < 0.01)
        #expect(abs(high.height - low.height) < 0.01)
    }

    /// The rows below the first one start at half a point when the cell has
    /// an odd number of device pixels: each kind of glyph must still land on
    /// the same pixels of its cell as in the first row.
    @Test(arguments: ["Mgx", "\u{1b}[4;9mline", "│┼█▀", "سلام", "\u{1b}[1mسلام", "\u{F121}\u{E0B0}", "e\u{301}\u{4E2D}", "😀"])
    func aRowAtHalfAPointDrawsTheSamePixels(_ text: String) throws {
        let settings = Settings(config: ConfigFile(text: "[font]\nfamily = \"Maple Mono\"\nsize = 11.0\nline_height = 1.1\n"))
        let view = TerminalView(settings: settings, environment: [:])
        #expect(view.cell.height == 16.5)
        view.setFrameSize(NSSize(width: 100, height: 100))
        view.terminal.write("\(text)\r\n\(text)")
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.pixelsWide == 200)
        let top = settings.padding * 2
        var differ = 0
        var inked = 0
        for y in top..<(top + 33) {
            for x in 0..<rep.pixelsWide {
                let color = rep.colorAt(x: x, y: y)
                if color != rep.colorAt(x: x, y: y + 33) { differ += 1 }
                if color != rep.colorAt(x: 0, y: 0) { inked += 1 }
            }
        }
        #expect(inked > 0)
        #expect(differ == 0, "\(differ) pixels differ between the rows")
    }

    @Test func theFeaturesChangeTheDrawnLetters() throws {
        // cv04 gives Maple Mono's `l` another shape, so its ink differs.
        let plain = try #require(inkBox("l", font: "family = \"Maple Mono\"\n").box)
        let variant = try #require(inkBox("l", font: "family = \"Maple Mono\"\nfeatures = [\"cv04\"]\n").box)
        #expect(variant != plain)
    }

    /// The pixels of the red that SGR 31 gives.
    private func isRed(_ color: NSColor, _: NSColor) -> Bool {
        color.redComponent - max(color.greenComponent, color.blueComponent) > 0.3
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

    @Test func anIconInPersianTextIsFittedToItsCell() {
        // "سل <icon> م": the run spans six cells and the icon, in column 3,
        // shows at column 2. It is fitted and placed as it is alone.
        let red = "\u{1B}[31m\u{F121}\u{1B}[0m"
        let (inRun, cell) = ink("سل \(red) م", matches: isRed)
        let (alone, _) = ink(red, matches: isRed)
        let icon = try! #require(inRun)
        let reference = try! #require(alone)
        #expect(icon.minX >= 2 * cell.width - 0.5 && icon.maxX <= 3 * cell.width + 0.5, "\(icon) for a cell of \(cell)")
        #expect(abs(icon.width - reference.width) < 0.5, "\(icon) against \(reference)")
        #expect(abs(icon.minY - reference.minY) < 0.5 && abs(icon.maxY - reference.maxY) < 0.5, "\(icon) against \(reference)")
    }
}
