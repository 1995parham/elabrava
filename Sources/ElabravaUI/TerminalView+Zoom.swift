import AppKit
import ElabravaCore

/// ⌘+, ⌘− and ⌘0 (the View menu) and the control socket's `zoom`: the font
/// size of this terminal in the steps of `FontZoom`. The window keeps its
/// frame; the grid gets the columns and rows that fit, and the program gets
/// the new size, as after a resize.
extension TerminalView {
    /// ⌘+ and ⌘=.
    @objc func increaseFontSize(_ sender: Any?) { zoom(.larger) }

    /// ⌘−.
    @objc func decreaseFontSize(_ sender: Any?) { zoom(.smaller) }

    /// ⌘0: the size of the config file.
    @objc func resetFontSize(_ sender: Any?) { zoom(.reset) }

    /// One step of the font size; nothing happens at the end of the range.
    func zoom(_ step: FontZoom.Step) {
        let size = FontZoom.apply(step, to: fontSize, configured: settings.fontSize)
        guard size != fontSize else { return }
        fontSize = size
        fonts = TerminalFonts(family: settings.fontFamily, size: CGFloat(size))
        cell = fonts.cell
        // The grid, the terminal's pixels and the pty's size, as a resize does.
        setFrameSize(frame.size)
        inputContext?.invalidateCharacterCoordinates()
    }
}
