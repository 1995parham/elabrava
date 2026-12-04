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
        let inset = ((tall.cell.height - plain.cell.height) / 2).rounded(.down)
        #expect(abs(high.minY - low.minY - inset) < 0.01)
        #expect(abs(high.height - low.height) < 0.01)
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
