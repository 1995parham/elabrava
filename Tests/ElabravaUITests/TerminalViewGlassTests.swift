import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// `[window] opacity` and `blur`, drawn into a bitmap: no shell, and the
/// window is never shown.
@MainActor @Suite struct TerminalViewGlassTests {
    init() { TerminalFonts.register() }

    private func settings(_ window: String) -> Settings { Settings(config: ConfigFile(text: "[window]\n" + window)) }

    /// The alpha of each pixel of the view after `text` is written.
    /// `prepare` runs on the view before it is drawn.
    private func alphas(
        _ settings: Settings, _ text: String, prepare: (TerminalView) -> Void = { _ in }
    ) -> (view: TerminalView, rep: NSBitmapImageRep) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 10 * view.cell.width + 2 * padding, height: 2 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        prepare(view)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return (view, rep)
    }

    /// The pixel at the middle of a cell of the first row.
    private func middle(of column: Int, _ view: TerminalView, _ rep: NSBitmapImageRep) -> NSColor {
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let x = (CGFloat(view.settings.padding) + (CGFloat(column) + 0.5) * view.cell.width) * scale
        let y = (CGFloat(view.settings.padding) + 0.5 * view.cell.height) * scale
        return rep.colorAt(x: Int(x), y: Int(y))!
    }

    @Test func onlyTheDefaultBackgroundLetsThrough() {
        let (view, rep) = alphas(settings("opacity = 0.5\n"), "\u{1B}[41m \u{1B}[0m \u{1B}[7m \u{1B}[0m")
        #expect(abs(rep.colorAt(x: 1, y: 1)!.alphaComponent - 0.5) < 0.02, "the padding")
        #expect(abs(middle(of: 1, view, rep).alphaComponent - 0.5) < 0.02, "a blank cell")
        #expect(middle(of: 0, view, rep).alphaComponent > 0.98, "a red cell")
        #expect(middle(of: 2, view, rep).alphaComponent > 0.98, "an inverse cell")
    }

    @Test func theTextCoversAll() {
        let (_, rep) = alphas(settings("opacity = 0.2\n"), "\u{2588}\u{2588}MW")
        var most: CGFloat = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh { most = max(most, rep.colorAt(x: x, y: y)!.alphaComponent) }
        }
        #expect(most > 0.98)
    }

    @Test func theSelectionAndTheCursorCoverAll() {
        // Blank cells of the default background: the selection is on
        // columns 1 to 3 and the cursor on column 6.
        func draw(_ settings: Settings) -> (view: TerminalView, rep: NSBitmapImageRep) {
            alphas(settings, "\u{1B}[7G") { view in
                view.drawsCursor = true
                view.terminal.select(
                    SelectionRange(start: GridPoint(column: 1, row: 0), end: GridPoint(column: 3, row: 0)))
            }
        }
        let (view, rep) = draw(settings("opacity = 0.3\n"))
        let (opaque, solid) = draw(.standard)
        for (column, name) in [(2, "a selected cell"), (6, "the cursor")] {
            let glass = middle(of: column, view, rep).usingColorSpace(.sRGB)!
            let plain = middle(of: column, opaque, solid).usingColorSpace(.sRGB)!
            #expect(glass.alphaComponent > 0.98, "\(name)")
            // The same colour as in an opaque window.
            #expect(abs(glass.redComponent - plain.redComponent) < 0.02, "\(name)")
            #expect(abs(glass.blueComponent - plain.blueComponent) < 0.02, "\(name)")
        }
        #expect(abs(middle(of: 8, view, rep).alphaComponent - 0.3) < 0.02, "a blank cell")
    }

    @Test func anOpaqueWindowIsUnchanged() {
        let (view, rep) = alphas(.standard, "")
        #expect(middle(of: 3, view, rep).alphaComponent > 0.98)
    }

    @Test func theWindowGetsGlassOnlyWhenItShows() {
        // A plain view stands for the terminal, so no shell starts.
        func window(_ settings: Settings) -> (TerminalWindow, NSView) {
            let window = TerminalWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .resizable],
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let view = NSView()
            window.setTerminal(view, settings: settings)
            return (window, view)
        }
        let (opaque, plain) = window(settings("blur = true\n"))
        #expect(opaque.contentView === plain && opaque.isOpaque)
        let (clear, bare) = window(settings("opacity = 0.85\n"))
        #expect(clear.contentView === bare && !clear.isOpaque)
        // A clear pixel still takes the clicks (`opacity = 0`).
        #expect(!clear.ignoresMouseEvents)
        let (blurred, terminal) = window(settings("opacity = 0.85\nblur = true\n"))
        let glass = try! #require(blurred.contentView as? NSVisualEffectView)
        #expect(terminal.superview === glass && terminal.frame == glass.bounds)
        #expect(glass.blendingMode == .behindWindow && glass.state == .active)
    }
}
