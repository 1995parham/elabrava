/// Turns the deltas of a mouse wheel or a trackpad into whole rows.
///
/// A trackpad sends many small deltas in points; their fractions add up
/// here, so a slow swipe still moves the text, one row at a time, and what
/// is left of a row waits for the next event. A turn the other way drops
/// what was left, so the text follows the fingers at once.
public struct ScrollAccumulator: Sendable, Equatable {
    /// The rows one line of a mouse wheel moves; a wheel's delta is in lines.
    public static let rowsPerWheelLine = 3.0

    private var pending = 0.0

    public init() {}

    /// The rows to move for one event: negative into the history (up),
    /// positive toward the bottom, as `ghostty_terminal_scroll_viewport`
    /// takes them. `delta` is the event's vertical delta, positive when the
    /// person scrolls up (`NSEvent.scrollingDeltaY`); it is in points when
    /// `precise` (a trackpad, a Magic Mouse), else in lines. `rowHeight` is
    /// the height of a row in points.
    public mutating func rows(delta: Double, precise: Bool, rowHeight: Double) -> Int {
        let amount = precise ? delta / max(rowHeight, 1) : delta * Self.rowsPerWheelLine
        if amount == 0 { return 0 }
        if pending != 0, (pending > 0) != (amount > 0) { pending = 0 }
        pending += amount
        let whole = pending.rounded(.towardZero)
        pending -= whole
        return -Int(whole)
    }

    /// Drops what is left, as when a new swipe begins.
    public mutating func reset() { pending = 0 }
}
