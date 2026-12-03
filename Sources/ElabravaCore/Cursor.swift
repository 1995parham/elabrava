import Foundation

/// The cursor's shape. A program sets it with DECSCUSR (`CSI Ps SP q`):
/// 1 and 2 a block, 3 and 4 an underline, 5 and 6 a bar (Neovim's insert
/// mode, zsh's vi mode); the odd numbers blink. 0 goes back to `[cursor]`.
/// The raw values are the config's.
public enum CursorShape: String, Sendable, Equatable {
    case block
    case bar
    case underline
    /// The outline of a block: the cursor of a window that is not key.
    case hollow = "block_hollow"

    /// The shape the cursor is drawn with now, or nil for none: a window
    /// that is not key shows a hollow block, steady; in the key window a
    /// blinking cursor is gone in the off half of its blink (`CursorBlink`).
    public func shown(focused: Bool, blinkOn: Bool) -> CursorShape? {
        guard focused else { return .hollow }
        return blinkOn ? self : nil
    }

    /// The rectangles to fill for this shape in one cell, in device pixels
    /// from the cell's top left and whole pixels; `metrics` gives the cell,
    /// the underline's place and the line width. A block fills the cell. A
    /// bar is at the cell's left edge, where text goes in; in a right-to-left
    /// run (`rightToLeft`) text goes in on the right, so the bar is there.
    /// An underline sits where the font's underline is, so it does not hide
    /// the letter; the hollow block is four edges.
    public func pieces(_ metrics: Decoration.Metrics, rightToLeft: Bool = false) -> [BoxDrawing.Rect] {
        let width = metrics.width
        let height = metrics.height
        // At least two device pixels, so a bar is seen on a 1x display too.
        let thick = min(max(2, metrics.thickness.rounded()), (width / 2).rounded(.down))
        switch self {
        case .block:
            return [BoxDrawing.Rect(x: 0, y: 0, width: width, height: height)]
        case .bar:
            return [BoxDrawing.Rect(x: rightToLeft ? width - thick : 0, y: 0, width: thick, height: height)]
        case .underline:
            let top = min((metrics.baseline + metrics.underline).rounded(), height - thick)
            return [BoxDrawing.Rect(x: 0, y: top, width: width, height: thick)]
        case .hollow:
            let edge = max(1, metrics.thickness.rounded())
            return [
                BoxDrawing.Rect(x: 0, y: 0, width: width, height: edge),
                BoxDrawing.Rect(x: 0, y: height - edge, width: width, height: edge),
                BoxDrawing.Rect(x: 0, y: edge, width: edge, height: height - 2 * edge),
                BoxDrawing.Rect(x: width - edge, y: edge, width: edge, height: height - 2 * edge),
            ]
        }
    }
}

/// The cursor a terminal starts with and goes back to on `CSI 0 q` and a
/// full reset (`[cursor]`).
public struct CursorOptions: Sendable, Equatable {
    /// Block, bar or underline; never the hollow block.
    public var style: CursorShape
    /// Whether that cursor blinks.
    public var blink: Bool

    public init(style: CursorShape, blink: Bool) {
        self.style = style
        self.blink = blink
    }

    /// The shapes `[cursor] style` takes.
    public static let styles: Set<CursorShape> = [.block, .bar, .underline]
}

/// The blink of the cursor: on for `interval`, off for `interval`, from
/// `start`. A key starts it again on, so the cursor stays solid while you
/// type. Times are seconds on one clock (`systemUptime`).
public struct CursorBlink: Sendable, Equatable {
    /// Each half of the blink, as Ghostty's.
    public static let interval: TimeInterval = 0.6

    /// When the current blink began, with the cursor on.
    public private(set) var start: TimeInterval

    public init(start: TimeInterval = 0) {
        self.start = start
    }

    /// Whether the cursor blinks at all: the program (or `[cursor] blink`)
    /// asks for it, the window is key and Reduce Motion is off. Otherwise it
    /// is steady.
    public static func blinks(requested: Bool, focused: Bool, reduceMotion: Bool) -> Bool {
        requested && focused && !reduceMotion
    }

    /// A key at `now`: the cursor shows, and the blink starts again from there.
    public mutating func restart(at now: TimeInterval) {
        start = now
    }

    /// Whether the cursor shows at `now`: in the first half of each period.
    /// A time before `start` (a clock that went back) shows it.
    public func isOn(at now: TimeInterval) -> Bool {
        guard now >= start else { return true }
        return Int(((now - start) / Self.interval).rounded(.down)) % 2 == 0
    }

    /// The next time after `now` at which the cursor turns on or off.
    public func nextChange(after now: TimeInterval) -> TimeInterval {
        guard now >= start else { return start + Self.interval }
        let halves = ((now - start) / Self.interval).rounded(.down) + 1
        return start + halves * Self.interval
    }
}

extension Screen {
    /// Whether the cursor's cell is in a right-to-left run, where text goes
    /// in on the right of the letter: a bar is drawn on that side.
    public var cursorRightToLeft: Bool {
        guard let cursor, rows.indices.contains(cursor.row) else { return false }
        return Bidi.rightToLeftRun(containing: cursor.column, in: Bidi.runs(rows[cursor.row].map(\.text))) != nil
    }
}
