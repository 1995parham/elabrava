import Foundation
import GhosttyVt

/// Synchronized output (mode 2026) and grapheme clusters (mode 2027).
extension Terminal {
    /// A program that sets mode 2026 asks the terminal not to show the
    /// screen until it resets the mode: neovim and tmux redraw a whole
    /// screen inside such a "render hold", so a frame drawn in the middle
    /// shows half of the old and half of the new screen. The library tells
    /// when a hold begins and ends (also on a reset and a resize); the view
    /// does not draw while one lasts (`TerminalView+Redraw`).
    func connectRenderHold() {
        let hold: GhosttyTerminalRenderHoldFn = { _, userdata, held in
            guard let userdata else { return }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            terminal.isHeld = held
            terminal.onRenderHold?(held)
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_RENDER_HOLD, unsafeBitCast(hold, to: UnsafeRawPointer.self))
    }

    /// Grapheme clustering (mode 2027) on by default, as in Ghostty: a flag
    /// (two regional indicators), an emoji with a skin tone or a ZWJ
    /// sequence and a letter with its marks take one cell, two wide for an
    /// emoji, instead of one cell for each code point. A program may still
    /// turn it off, and a reset turns it on again.
    func clusterGraphemes() {
        var config = GhosttyTerminalModeConfig(mode: ghostty_mode_new(2027, false), value: true)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &config)
    }
}
