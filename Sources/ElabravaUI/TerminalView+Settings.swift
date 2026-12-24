import AppKit
import ElabravaCore

/// Settings that change while the terminal runs: the config file was saved,
/// or macOS changed between light and dark.
extension TerminalView {
    /// Shows `new`: the fonts and the cell, the padding, the colours and the
    /// Option key at once. The window keeps its size, so the grid gets the
    /// columns and rows that now fit, and the program hears of them. The
    /// shell and the scrollback stay: they are for new tabs.
    func apply(_ new: Settings) {
        let old = settings
        settings = new
        if new.fontFamily != old.fontFamily || new.fontSize != old.fontSize || new.fontStyle != old.fontStyle
            || new.lineHeight != old.lineHeight || new.fontFeatures != old.fontFeatures
        {
            // ⌘+ and ⌘− go on from the size that shows.
            fontSize = new.fontSize
            fonts = TerminalFonts(new, size: CGFloat(fontSize))
            cell = fonts.cell
        }
        if new.theme != old.theme { terminal.apply(new.theme) }
        terminal.apply(new.colorScheme)
        terminal.clipboard = new.clipboard
        terminal.linkRules = new.linkRules
        if new.tmuxTabs.reconnect != old.tmuxTabs.reconnect { applyReconnect(new.tmuxTabs.reconnect) }
        if new.images != old.images { terminal.apply(new.images) }
        if new.cursorOptions != old.cursorOptions {
            terminal.apply(new.cursorOptions)
            // The render state learns the new blink, and the timer follows it.
            _ = terminal.changedRows()
            updateBlink()
        }
        if new.agentStatus != old.agentStatus { applyAgentStatus(new.agentStatus) }
        tabColorChanged()
        // `[window] scrollbar` and the knob's colour.
        followScroll()
        showScrollIndicator()
        setFrameSize(frame.size)
        needsDisplay = true
    }
}
