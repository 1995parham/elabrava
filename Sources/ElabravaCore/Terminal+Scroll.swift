import Foundation
import GhosttyVt

/// The viewport over the history, and the mouse for a program that asked
/// for it. The library keeps the history; the viewport is the part shown.
extension Terminal {
    /// A mouse button, as a program that asked for the mouse gets it.
    public enum MouseButton: Sendable {
        case left, right, middle
    }

    /// What a mouse button did; `motion` is a drag with it held.
    public enum MouseAction: Sendable {
        case press, release, motion
    }

    /// The keys held with a mouse event.
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        // The bits of GhosttyMods (key/event.h); its macros do not reach Swift.
        public static let shift = Modifiers(rawValue: 1 << 0)
        public static let control = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    /// Moves the viewport: negative rows into the history, positive toward
    /// the bottom. It stops at either end.
    public func scroll(rows: Int) {
        guard rows != 0 else { return }
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA
        behavior.value.delta = rows
        ghostty_terminal_scroll_viewport(terminal, behavior)
    }

    /// Moves the viewport by whole screens: negative up, positive down.
    public func scroll(pages: Int) { scroll(rows: pages * rowCount) }

    /// Back to the bottom, where the program writes.
    public func scrollToBottom() {
        guard !isAtBottom else { return }
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM
        ghostty_terminal_scroll_viewport(terminal, behavior)
    }

    /// Shift-Page Up and Shift-Page Down: the viewport moves `pages`
    /// screens. False on the alternate screen, which has no history, so the
    /// key goes to the program as Page Up or Page Down.
    public func scrollPage(_ pages: Int) -> Bool {
        guard !isAlternateScreen else { return false }
        scroll(pages: pages)
        return true
    }

    /// The bottom of the screen, where the program writes, even when the
    /// viewport shows the history: an agent reads this through the control
    /// socket while the person reads the history. The viewport stays where
    /// it is.
    public func activeScreen() -> Screen {
        guard !isAtBottom else { return screen() }
        var bar = GhosttyTerminalScrollbar()
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &bar)
        scrollToBottom()
        let active = screen()
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
        behavior.value.row = Int(bar.offset)
        ghostty_terminal_scroll_viewport(terminal, behavior)
        return active
    }

    /// Whether the viewport shows the bottom, and so follows the output.
    public var isAtBottom: Bool {
        var active = true
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_VIEWPORT_ACTIVE, &active)
        return active
    }

    /// The rows of history above the screen.
    public var historyRows: Int {
        var rows = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_SCROLLBACK_ROWS, &rows)
        return rows
    }

    /// Whether the program asked for mouse events (vim, htop, tmux with
    /// `mouse on`): a click and the wheel then go to it.
    public var reportsMouse: Bool {
        var tracking = false
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &tracking)
        return tracking
    }

    /// Whether the program shows the alternate screen, which has no history.
    public var isAlternateScreen: Bool {
        var screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen)
        return screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// The wheel, turned into `rows` by a `ScrollAccumulator`. A program
    /// that asked for the mouse gets one wheel event per row; on the
    /// alternate screen with alternate scroll (mode 1007, on by default) a
    /// program gets the up or down arrow per row, as `less` and `man`
    /// expect; else the viewport moves. Returns the bytes for the program,
    /// empty when the viewport moved.
    public func wheel(rows: Int, at location: GridLocation, modifiers: Modifiers = []) -> Data {
        guard rows != 0 else { return Data() }
        if reportsMouse {
            let button = rows < 0 ? GHOSTTY_MOUSE_BUTTON_FOUR : GHOSTTY_MOUSE_BUTTON_FIVE
            var out = Data()
            for _ in 0..<abs(rows) {
                out += encodeMouse(GHOSTTY_MOUSE_ACTION_PRESS, button: button, at: location, modifiers: modifiers)
            }
            return out
        }
        if isAlternateScreen, mode(1007) {
            let key = rows < 0 ? GHOSTTY_KEY_ARROW_UP : GHOSTTY_KEY_ARROW_DOWN
            return (0..<abs(rows)).reduce(into: Data()) { out, _ in out += encodeKey(key) }
        }
        scroll(rows: rows)
        return Data()
    }

    /// A press, a release or a drag of a button, for a program that asked
    /// for the mouse; empty when it did not, or when its mode leaves the
    /// event out.
    public func mouse(
        _ action: MouseAction, button: MouseButton, at location: GridLocation, modifiers: Modifiers = []
    ) -> Data {
        guard reportsMouse else { return Data() }
        let code =
            switch button {
            case .left: GHOSTTY_MOUSE_BUTTON_LEFT
            case .right: GHOSTTY_MOUSE_BUTTON_RIGHT
            case .middle: GHOSTTY_MOUSE_BUTTON_MIDDLE
            }
        let kind =
            switch action {
            case .press: GHOSTTY_MOUSE_ACTION_PRESS
            case .release: GHOSTTY_MOUSE_ACTION_RELEASE
            case .motion: GHOSTTY_MOUSE_ACTION_MOTION
            }
        var pressed = action != .release
        ghostty_mouse_encoder_set(mouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &pressed)
        return encodeMouse(kind, button: code, at: location, modifiers: modifiers)
    }

    /// The pointer moved with no button held. Only a program that asked for
    /// every motion (any-event tracking, mode 1003) gets it, and only when
    /// the pointer reaches another cell; with SGR-Pixels (mode 1016) every
    /// move goes. The library's encoder decides both: it reads the tracking
    /// mode the program set and remembers the last cell it reported, which
    /// a press or a drag sets too. Empty in every other case, and for a
    /// place outside the grid.
    public func hover(at location: GridLocation, modifiers: Modifiers = []) -> Data {
        guard reportsMouse else { return Data() }
        var pressed = false
        ghostty_mouse_encoder_set(mouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &pressed)
        return encodeMouse(GHOSTTY_MOUSE_ACTION_MOTION, button: nil, at: location, modifiers: modifiers)
    }

    /// One mouse event through the library's encoder, in the format and the
    /// tracking mode the program set; a nil `button` is a motion with none.
    private func encodeMouse(
        _ action: GhosttyMouseAction, button: GhosttyMouseButton?, at location: GridLocation, modifiers: Modifiers
    ) -> Data {
        ghostty_mouse_encoder_set_from_terminal(mouseEncoder, terminal)
        var on = true
        ghostty_mouse_encoder_set(mouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &on)
        var size = GhosttyMouseEncoderSize()
        size.size = MemoryLayout<GhosttyMouseEncoderSize>.size
        size.screen_width = UInt32(columns * cellWidth)
        size.screen_height = UInt32(rowCount * cellHeight)
        size.cell_width = UInt32(cellWidth)
        size.cell_height = UInt32(cellHeight)
        ghostty_mouse_encoder_set(mouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size)
        ghostty_mouse_event_set_action(mouseEvent, action)
        if let button {
            ghostty_mouse_event_set_button(mouseEvent, button)
        } else {
            ghostty_mouse_event_clear_button(mouseEvent)
        }
        ghostty_mouse_event_set_mods(mouseEvent, modifiers.rawValue)
        // The encoder takes pixels; a location is in cells, so a cell is
        // `cellWidth` by `cellHeight` here, the size the terminal was given.
        ghostty_mouse_event_set_position(
            mouseEvent,
            GhosttyMousePosition(x: Float(location.x * Double(cellWidth)), y: Float(location.y * Double(cellHeight))))
        var buffer = [UInt8](repeating: 0, count: 128)
        var written = 0
        guard ghostty_mouse_encoder_encode(mouseEncoder, mouseEvent, &buffer, buffer.count, &written) == GHOSTTY_SUCCESS
        else { return Data() }
        return Data(buffer.prefix(written))
    }

    /// One key press through the library's key encoder, in the modes the
    /// program set (an application cursor key sends `ESC O A`).
    private func encodeKey(_ key: GhosttyKey) -> Data {
        ghostty_key_encoder_set_from_terminal(keyEncoder, terminal)
        ghostty_key_event_set_action(keyEvent, GHOSTTY_KEY_ACTION_PRESS)
        ghostty_key_event_set_key(keyEvent, key)
        ghostty_key_event_set_mods(keyEvent, 0)
        var buffer = [UInt8](repeating: 0, count: 32)
        var written = 0
        guard ghostty_key_encoder_encode(keyEncoder, keyEvent, &buffer, buffer.count, &written) == GHOSTTY_SUCCESS
        else { return Data() }
        return Data(buffer.prefix(written))
    }
}
