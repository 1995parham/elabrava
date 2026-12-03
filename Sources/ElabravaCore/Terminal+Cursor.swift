import Foundation
import GhosttyVt

/// The cursor's shape and blink. libghostty-vt parses DECSCUSR and keeps
/// both; the render state gives them to the view (`Screen.cursorShape`,
/// `Screen.cursorBlinks`).
extension Terminal {
    /// The cursor of `[cursor]`, which `CSI 0 q` and a full reset go back
    /// to. While no program set a shape, it applies at once; a shape a
    /// program set stays.
    public func apply(_ cursor: CursorOptions) {
        cursorOptions = cursor
        cursorOnAlternate = isAlternateScreen
        var style = GhosttyCursorStyle(cursor.style)
        var blink = cursor.blink
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_STYLE, &style)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_BLINK, &blink)
    }

    /// Applies `[cursor]` again when the other screen comes to show. The
    /// library writes the default shape only into the screen that shows, and
    /// leaving the alternate screen does not bring the shape back, so a
    /// change of the file during `less` would leave the shell on the old
    /// shape. A shape a program set still stays.
    func followCursorDefaults() {
        guard isAlternateScreen != cursorOnAlternate else { return }
        apply(cursorOptions)
    }

    /// Whether the cursor shows and should blink, at the last update
    /// (`changedRows` or `screen`).
    public var cursorBlinks: Bool {
        var cursor = GhosttyRenderStateCursor()
        cursor.size = MemoryLayout<GhosttyRenderStateCursor>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
        return cursor.visible && cursor.blinking
    }
}

extension CursorShape {
    /// The shape of a `GhosttyCursorStyle`; a value the pin does not know is a block.
    init(_ style: GhosttyCursorStyle) {
        switch style {
        case GHOSTTY_CURSOR_STYLE_BAR: self = .bar
        case GHOSTTY_CURSOR_STYLE_UNDERLINE: self = .underline
        case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW: self = .hollow
        default: self = .block
        }
    }
}

extension GhosttyCursorStyle {
    init(_ shape: CursorShape) {
        switch shape {
        case .block: self = GHOSTTY_CURSOR_STYLE_BLOCK
        case .bar: self = GHOSTTY_CURSOR_STYLE_BAR
        case .underline: self = GHOSTTY_CURSOR_STYLE_UNDERLINE
        case .hollow: self = GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW
        }
    }
}
