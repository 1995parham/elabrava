import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The font size steps, with no window and no shell: the grid is read from
/// the terminal.
@MainActor @Suite struct TerminalViewZoomTests {
    init() { TerminalFonts.register() }

    private func view(_ settings: Settings = .standard) -> TerminalView {
        let view = TerminalView(settings: settings, environment: [:])
        view.setFrameSize(NSSize(width: 640, height: 400))
        return view
    }

    @Test func aBiggerFontKeepsTheFrameAndFitsFewerCells() {
        let view = view()
        let (columns, rows, cell) = (view.columns, view.rows, view.cell)
        view.zoom(.larger)
        #expect(view.fontSize == Settings.standard.fontSize + 1)
        #expect(view.frame.size == NSSize(width: 640, height: 400))
        #expect(view.cell.width >= cell.width && view.cell.height > cell.height)
        #expect(view.rows < rows && view.columns <= columns)
        #expect(view.terminal.cellHeight == view.pixelCell.height)
        for _ in 0..<4 { view.zoom(.larger) }
        #expect(view.columns < columns)
    }

    @Test func smallerAndResetGoBack() {
        let view = view()
        let (columns, rows) = (view.columns, view.rows)
        view.zoom(.smaller)
        #expect(view.fontSize == Settings.standard.fontSize - 1)
        #expect(view.rows > rows)
        view.zoom(.reset)
        #expect(view.fontSize == Settings.standard.fontSize)
        #expect(view.columns == columns && view.rows == rows)
    }

    @Test func theSizeStopsAtTheEndsOfTheRange() {
        let view = view()
        for _ in 0..<40 { view.zoom(.larger) }
        #expect(view.fontSize == 72)
        #expect(view.columns >= 2 && view.rows >= 1)
        for _ in 0..<60 { view.zoom(.smaller) }
        #expect(view.fontSize == 6)
    }

    @Test func aNewSizeInTheConfigIsWhereTheNextStepStarts() {
        var settings = Settings.standard
        settings.fontSize = 14
        let view = TerminalView(settings: settings, environment: [:])
        settings.fontSize = 18
        view.apply(settings)
        #expect(view.fontSize == 18)
        view.zoom(.larger)
        #expect(view.fontSize == 20)
    }

    /// A window on a display of the scale the test sets.
    private final class ScaledWindow: NSWindow {
        var scale: CGFloat = 2
        override var backingScaleFactor: CGFloat { scale }
    }

    @Test func aDisplayOfAnotherScaleMakesTheCellAgain() {
        // In a window the view starts its program.
        var settings = Settings.standard
        settings.shell = "/bin/cat"
        let view = view(settings)
        defer { view.hangUp() }
        let (columns, width) = (view.columns, view.cell.width)
        #expect(width == 8.5 && view.pixelCell.width == 17)
        let window = ScaledWindow(
            contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.scale = 1
        window.contentView = view
        #expect(view.cell.width == 9 && view.pixelCell.width == 9)
        #expect(view.terminal.cellWidth == 9 && view.columns < columns)
        // Zoom and a new config keep the display's scale.
        view.zoom(.larger)
        view.zoom(.reset)
        #expect(view.cell.width == 9)
        window.scale = 2
        view.viewDidChangeBackingProperties()
        #expect(view.cell.width == 8.5 && view.terminal.cellWidth == 17)
        #expect(view.columns == columns)
        window.contentView = nil
    }
}
