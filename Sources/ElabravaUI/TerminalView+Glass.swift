import AppKit
import ElabravaCore

/// `[window] opacity` in the terminal view: only the default background lets
/// through what is under the window. The selection and the cursor are drawn
/// over it with an alpha of their own, so they get the background put under
/// them at full alpha.
extension TerminalView {
    /// Puts the screen's `background` at full alpha behind what is drawn in
    /// `rect`: what is opaque there (a cell a program colours, a glyph) stays
    /// as it is, and the rest looks as on an opaque window.
    func coverBackground(_ rect: CGRect, with background: RGB) {
        guard settings.translucent else { return }
        NSColor(background).setFill()
        rect.fill(using: .destinationOver)
    }
}
