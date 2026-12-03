import AppKit
import ElabravaCore

/// `[window] opacity` and `[window] blur`. A translucent window draws no
/// background of its own: the terminal view fills the cells of the default
/// background at the config's opacity, and every other colour (the text,
/// the cursor, the selection, a cell a program colours) as it is. With blur,
/// an `NSVisualEffectView` behind the terminal blurs what is under the window.
extension TerminalWindow {
    /// Makes `view` the window's content, behind glass when `settings` asks.
    func setTerminal(_ view: NSView, settings: Settings) {
        guard settings.translucent else {
            contentView = view
            return
        }
        isOpaque = false
        backgroundColor = .clear
        // Set, not left at its default: by default a click on a pixel of
        // alpha 0 (`opacity = 0`) goes to the window below.
        ignoresMouseEvents = false
        guard settings.blursBehind else {
            contentView = view
            return
        }
        let glass = NSVisualEffectView()
        glass.blendingMode = .behindWindow
        glass.material = .underWindowBackground
        // Blurred in the background too, where an agent's tab often is.
        glass.state = .active
        contentView = glass
        view.frame = glass.bounds
        view.autoresizingMask = [.width, .height]
        glass.addSubview(view)
    }
}
