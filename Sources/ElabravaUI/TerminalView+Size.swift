import AppKit
import ElabravaCore

/// The cell in the pixels the terminal reports (`Terminal+Size`) and places
/// images with: whole device pixels of the window's display, as kitty and
/// Ghostty report them. The view's cell stays in points.
extension TerminalView {
    /// The cell in device pixels, for `Terminal.resize` and the pty's size.
    var pixelCell: (width: Int, height: Int) {
        let scale = Double(fonts.scale)
        return (
            Terminal.pixels(points: Double(cell.width), scale: scale),
            Terminal.pixels(points: Double(cell.height), scale: scale)
        )
    }

    /// The faces and the cell of `settings` at `fontSize`, for the window's
    /// display; the scale stays while the view is in no window. The caller
    /// then gives the grid the new cell (`setFrameSize`).
    func makeFonts() {
        fonts = TerminalFonts(settings, size: CGFloat(fontSize), scale: window?.backingScaleFactor ?? fonts.scale)
        cell = fonts.cell
        shapedLines = ShapedLines()
    }

    /// Makes the cell again when the window's display has another scale: a
    /// cell is whole device pixels, so its points change too, and the grid
    /// with them, as after a resize.
    func followScale() {
        guard let window, window.backingScaleFactor != fonts.scale else { return }
        makeFonts()
        setFrameSize(frame.size)
        inputContext?.invalidateCharacterCoordinates()
    }

    /// The window moved to a display of another scale: the cell has other
    /// device pixels, so the grid, the terminal and the program get them.
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        followScale()
    }
}
