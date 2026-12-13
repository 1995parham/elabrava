/// The viewport's place in the history, as the library gives it
/// (`GHOSTTY_TERMINAL_DATA_SCROLLBAR`), in rows.
public struct Scrollbar: Sendable, Equatable {
    /// The history and the screen together.
    public var total: Int
    /// The first row the viewport shows, from the top of the history.
    public var offset: Int
    /// The rows the viewport shows.
    public var length: Int

    public init(total: Int, offset: Int, length: Int) {
        self.total = total
        self.offset = offset
        self.length = length
    }

    /// The rows above the bottom screen: the largest offset.
    public var history: Int { max(total - length, 0) }

    /// Whether the viewport shows the bottom, where the program writes.
    public var isAtBottom: Bool { offset >= history }
}

/// When the scroll indicator shows (`[window] scrollbar`).
public enum ScrollbarMode: String, Sendable, Equatable {
    /// While the viewport is not at the bottom, while the pointer is near
    /// the right edge, and for a second after the viewport moves.
    case auto
    /// Whenever the screen has history.
    case always
    /// Never.
    case never
}

/// The thin bar at the right edge of a terminal that shows where the
/// viewport is in the history, as an overlay scroller does: whether it
/// shows now, where its knob is, and the row a drag or a click on it goes
/// to. The rules are in `docs/specs/scroll-indicator.md`.
public struct ScrollIndicator: Sendable, Equatable {
    /// Seconds the bar stays after the last move, the pointer's leave or
    /// the drag's end, before it fades in `auto`.
    public static let hideDelay = 1.0
    /// The knob's least height, in points, so a long history still shows it.
    public static let minimumKnob = 24.0
    /// How near the right edge the pointer shows the bar, in points.
    public static let edge = 16.0

    public var mode: ScrollbarMode
    /// The last scrollbar it followed; nil on the alternate screen, which
    /// has no history.
    public private(set) var bar: Scrollbar?
    /// The pointer is near the right edge (`edge`).
    public private(set) var pointerNear = false
    /// The person drags the knob.
    public private(set) var dragging = false
    /// The bar shows until this time (`systemUptime`) in `auto`.
    public private(set) var shownUntil = -Double.infinity

    public init(mode: ScrollbarMode = .auto) {
        self.mode = mode
    }

    /// Takes the library's scrollbar after a change. A move of the viewport
    /// shows the bar for `hideDelay`, unless `output` wrote it: output at
    /// the bottom moves the viewport with it, and output while the person
    /// reads the history moves the knob but is no scroll. A move that
    /// stays at the bottom (the history grew) is no scroll either. True
    /// when what the bar shows may have changed.
    @discardableResult
    public mutating func follow(_ new: Scrollbar?, now: Double, output: Bool = false) -> Bool {
        let old = bar
        guard new != old else { return false }
        bar = new
        if !output, let old, let new, old.offset != new.offset, !(old.isAtBottom && new.isAtBottom) {
            shownUntil = now + Self.hideDelay
        }
        return true
    }

    /// The pointer came near the right edge, or left it. When it leaves,
    /// the bar stays for `hideDelay`.
    @discardableResult
    public mutating func pointer(near: Bool, now: Double) -> Bool {
        guard near != pointerNear else { return false }
        pointerNear = near
        if !near { shownUntil = max(shownUntil, now + Self.hideDelay) }
        return true
    }

    /// A drag of the knob began or ended. When it ends, the bar stays for
    /// `hideDelay`.
    public mutating func drag(_ on: Bool, now: Double) {
        dragging = on
        if !on { shownUntil = max(shownUntil, now + Self.hideDelay) }
    }

    /// Whether the pointer at `x` points is near the right edge of a view
    /// `width` points wide.
    public static func isNearEdge(x: Double, width: Double) -> Bool {
        x >= width - edge && x <= width
    }

    /// Whether the bar shows at `now`: never with `never`, on the alternate
    /// screen or with no history; always with `always`; in `auto` while the
    /// viewport is not at the bottom, the pointer is near or drags, and
    /// until `shownUntil`.
    public func shows(at now: Double) -> Bool {
        guard mode != .never, let bar, bar.history > 0 else { return false }
        if mode == .always || dragging || pointerNear || !bar.isAtBottom { return true }
        return now < shownUntil
    }

    /// When the bar hides if nothing else happens: `shownUntil` when only
    /// the time keeps it, else nil.
    public func hidesAt(after now: Double) -> Double? {
        guard shows(at: now), mode == .auto, !dragging, !pointerNear, bar?.isAtBottom == true else { return nil }
        return shownUntil
    }

    /// The knob in a track `track` points tall, from the track's top:
    /// as tall as the viewport's share of the rows, at least `minimumKnob`,
    /// and as far down as the viewport. Nil with no history.
    public static func knob(_ bar: Scrollbar, track: Double) -> Knob? {
        guard bar.history > 0, bar.total > 0, track > 0 else { return nil }
        let share = track * Double(bar.length) / Double(bar.total)
        let height = min(max(share, minimumKnob), track)
        let place = Double(min(max(bar.offset, 0), bar.history)) / Double(bar.history)
        return Knob(top: (track - height) * place, height: height)
    }

    /// The row the viewport goes to when the knob's top is at `top` in a
    /// track `track` points tall: the knob's place over the room it moves
    /// in, as a share of the history, clamped to it.
    public static func row(knobTop top: Double, bar: Scrollbar, track: Double) -> Int {
        guard let knob = knob(bar, track: track) else { return bar.offset }
        let room = track - knob.height
        guard room > 0 else { return bar.offset }
        let place = min(max(top / room, 0), 1)
        return Int((place * Double(bar.history)).rounded())
    }

    /// A click on the track at `y` pages toward it: -1 above the knob, 1
    /// below it, 0 on it.
    public static func pages(at y: Double, knob: Knob) -> Int {
        if y < knob.top { return -1 }
        if y > knob.top + knob.height { return 1 }
        return 0
    }
}

/// The scroll indicator's knob, in points from the track's top.
public struct Knob: Sendable, Equatable {
    public var top: Double
    public var height: Double

    public init(top: Double, height: Double) {
        self.top = top
        self.height = height
    }
}
