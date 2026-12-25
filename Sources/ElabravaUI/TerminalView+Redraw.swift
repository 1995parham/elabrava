import AppKit
import ElabravaCore

/// Redraws only what changed: the rows that output changed, as libghostty
/// reports them (`Terminal.changedRows`), and the cursor's row before and
/// after. A full screen of 200 by 60 cells takes about 15 ms to draw, so a
/// key press or a line of output must not redraw all of it (2026-12-03).
extension TerminalView {
    /// The rectangle of row `y` of the grid, the full width of the view (the
    /// prompt marks are in the left padding).
    func rowRect(_ y: Int) -> CGRect {
        CGRect(x: 0, y: gridOrigin.y + CGFloat(y) * cell.height, width: bounds.width, height: cell.height)
    }

    /// Marks for drawing what output changed.
    func redraw(_ changed: Terminal.Changed) {
        guard let rects = redrawRects(changed) else {
            needsDisplay = true
            return
        }
        for rect in rects { setNeedsDisplay(rect) }
    }

    /// The rectangles that `changed` needs drawn again, or nil for all of
    /// the view: the changed rows and the cursor's row, where it was last
    /// drawn and where it is now. An image is not on the dirty rows (it can
    /// cover many), so a screen with one is drawn whole.
    func redrawRects(_ changed: Terminal.Changed) -> [CGRect]? {
        var rows: [Int]
        switch changed {
        case .none: rows = []
        case .all: return nil
        case .rows(let changed):
            if hasImages { return nil }
            rows = changed
        }
        if let row = drawnCursorRow { rows.append(row) }
        if let row = terminal.cursorRow { rows.append(row) }
        // A letter may reach out of its row (Persian marks, a tall glyph):
        // the old one's overhang goes too, and `drawsRow` draws the next rows
        // again inside the margin. The margin is whole device pixels: a
        // rectangle that ends inside a pixel leaves that pixel half drawn.
        let margin = ceil(cell.height / 2 * fonts.scale) / fonts.scale
        return Set(rows).sorted().map { rowRect($0).insetBy(dx: 0, dy: -margin) }
    }

    /// Whether the screen shows an image, which can cover many rows.
    var hasImages: Bool { !terminal.images().isEmpty }

    /// Whether row `y` must be drawn in this pass: it, or a row next to it
    /// whose letters may reach into it, is in the area being drawn. The
    /// left padding up to the prompt marks' right edge does not count: a
    /// command block's bar redraws only that strip (`TerminalView+CommandBlocks`).
    func drawsRow(_ y: Int) -> Bool {
        let row = rowRect(y).insetBy(dx: 0, dy: -cell.height)
        let left = gridOrigin.x - PromptMarkStyle.gap + 1
        return needsToDraw(CGRect(x: left, y: row.minY, width: row.maxX - left, height: row.height))
    }

    /// Whether a program's render hold (synchronized output, mode 2026)
    /// keeps the view from drawing what it writes now. The time decides,
    /// not only the timer, which a busy main run loop fires late.
    var holdsDrawing: Bool {
        terminal.isHeld && !holdExpired && ProcessInfo.processInfo.systemUptime - holdStarted < Self.holdLimit
    }

    /// How long a render hold is obeyed, in seconds.
    static let holdLimit: TimeInterval = 1

    /// A render hold began or ended. While it lasts, output draws nothing;
    /// at its end the view draws the whole screen once. A hold that lasts
    /// more than a second (a program that stopped half way) is not obeyed
    /// any more, as in Ghostty.
    func renderHold(_ held: Bool) {
        holdTimer?.invalidate()
        holdTimer = nil
        holdExpired = false
        holdStarted = ProcessInfo.processInfo.systemUptime
        guard held else {
            needsDisplay = true
            return
        }
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdLimit, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.holdExpired = true
                self.holdTimer = nil
                self.needsDisplay = true
            }
        }
    }
}
