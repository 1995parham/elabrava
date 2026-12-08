import AppKit
import ElabravaCore

/// The blink of one view's cursor: the phase (`CursorBlink`), whether the
/// cursor is in its on half now, and the timer of the next change.
struct CursorBlinkState {
    var blink = CursorBlink()
    var on = true
    var timer: Timer?
}

/// The cursor: its shape (block, bar or underline, as `[cursor]` or the
/// program's DECSCUSR set it), the hollow block of a window that is not
/// key, and the blink. The blink redraws only the cursor's row.
extension TerminalView {
    /// Whether the cursor is drawn as in the key window; nil draws none (a
    /// view with no window, as in most tests).
    var cursorFocused: Bool? { drawsCursor ?? window.map(\.isKeyWindow) }

    /// Draws the cursor of `screen` at its place (`cursorSpan`: on its
    /// letter in a right-to-left run, as wide as the letter shows), in the
    /// colour a program set (OSC 12) or the theme's. A block shows the
    /// letter under it in the cell's background colour (`Cell.cursorText`);
    /// a bar, an underline and the hollow block leave the letter as it is.
    func drawCursor(_ screen: Screen, origin: CGPoint) {
        guard let cursor = screen.cursor, let shown = cursorSpan(screen),
            let focused = cursorFocused, let shape = screen.cursorShape.shown(focused: focused, blinkOn: cursorBlink.on)
        else { return }
        let place = CGRect(
            x: origin.x + CGFloat(shown.span.lowerBound) * cell.width, y: origin.y + CGFloat(shown.row) * cell.height,
            width: CGFloat(shown.span.upperBound - shown.span.lowerBound) * cell.width, height: cell.height)
        let color = screen.cursorColor ?? settings.cursor
        guard shape == .block else {
            NSColor(color).setFill()
            let scale = window?.backingScaleFactor ?? 2
            var metrics = lineMetrics
            metrics.width = Double(place.width * scale)
            for piece in shape.pieces(metrics, rightToLeft: screen.cursorRightToLeft) {
                CGRect(
                    x: place.minX + piece.x / scale, y: place.minY + piece.y / scale, width: piece.width / scale,
                    height: piece.height / scale
                ).fill()
            }
            return
        }
        let row = screen.rows.indices.contains(cursor.row) ? screen.rows[cursor.row] : []
        NSColor(color).withAlphaComponent(0.75).setFill()
        place.fill()
        coverBackground(place, with: screen.background)
        drawUnderCursor(row, column: cursor.column, in: place, left: origin.x, on: screen.background, cursor: color)
    }

    /// A key was pressed: the cursor shows at once and stays solid for a
    /// half of the blink, so it does not blink while you type.
    func cursorTyped() {
        cursorBlink.blink.restart(at: ProcessInfo.processInfo.systemUptime)
        if !cursorBlink.on {
            cursorBlink.on = true
            redrawCursorRow()
        }
        cursorBlink.timer?.invalidate()
        cursorBlink.timer = nil
        updateBlink()
    }

    /// Starts or stops the blink's timer: it runs while the cursor shows and
    /// should blink, the window is key and Reduce Motion is off. A cursor
    /// that stops blinking shows.
    func updateBlink() {
        let blinks = CursorBlink.blinks(
            requested: terminal.cursorBlinks, focused: window?.isKeyWindow == true,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        guard blinks else {
            cursorBlink.timer?.invalidate()
            cursorBlink.timer = nil
            if !cursorBlink.on {
                cursorBlink.on = true
                redrawCursorRow()
            }
            return
        }
        guard cursorBlink.timer == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: cursorBlink.blink.nextChange(after: now) - now, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.blinkTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cursorBlink.timer = timer
    }

    /// The blink's timer fired: the cursor turns on or off, its row is drawn
    /// again, and the next change is timed.
    private func blinkTick() {
        cursorBlink.timer = nil
        let on = cursorBlink.blink.isOn(at: ProcessInfo.processInfo.systemUptime)
        if on != cursorBlink.on {
            cursorBlink.on = on
            redrawCursorRow()
        }
        updateBlink()
    }

    /// The row the cursor was last drawn on: all that a blink draws again.
    var cursorRowRect: CGRect? { drawnCursorRow.map(rowRect) }

    /// Marks only the cursor's row, never the whole view.
    private func redrawCursorRow() {
        if let rect = cursorRowRect { setNeedsDisplay(rect) }
    }
}
