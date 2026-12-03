import AppKit
import ElabravaCore

/// The cell in the pixels the terminal reports (`Terminal+Size`) and places
/// images with: whole device pixels of the window's display, as kitty and
/// Ghostty report them. The view's cell stays in points.
extension TerminalView {
    /// The cell in device pixels, for `Terminal.resize` and the pty's size.
    var pixelCell: (width: Int, height: Int) {
        let scale = Double(window?.backingScaleFactor ?? 2)
        return (
            Terminal.pixels(points: Double(cell.width), scale: scale),
            Terminal.pixels(points: Double(cell.height), scale: scale)
        )
    }

    /// The window moved to a display of another scale: the cell has other
    /// device pixels, so the terminal and the program get them, as after a
    /// resize.
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        setFrameSize(frame.size)
    }
}
