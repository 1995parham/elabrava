/// A click on the input of the prompt that waits now moves the shell's
/// cursor there (`[shell_integration] click_moves_cursor`), as Ghostty's
/// `cursor-click-to-move` and kitty's `click_events` do: the app sends
/// the left or right arrows that take the cursor from where it is to the
/// clicked character. The rules are in `docs/specs/shell-integration.md`.
///
/// The decision is on one logical line: the cells from where the input
/// starts (OSC 133 B) to the end of its last wrapped row. A line editor
/// moves its cursor by characters, so a character counts once whatever its
/// width.
public enum PromptClick {
    /// One cell of the input's line.
    public enum Cell: Sendable, Equatable {
        /// A character the shell wrote, a space too.
        case text
        /// A cell nothing was written to, or one the shell erased.
        case blank
        /// The second cell of a wide character.
        case wideTail
        /// The empty last cell of a row whose wide character did not fit
        /// and went on the next row.
        case wideHead
    }

    /// Whether a click with the mouse may move the cursor: the setting is
    /// on, the shell waits at its prompt (a B and no C since), the primary
    /// screen shows, the program does not take the mouse and the program
    /// in front is not tmux, which keeps the marks to itself.
    public static func applies(
        enabled: Bool, waiting: Bool, alternateScreen: Bool, reportsMouse: Bool, tmux: Bool
    ) -> Bool {
        enabled && waiting && !alternateScreen && !reportsMouse && !tmux
    }

    /// The arrows a click sends: negative for left, positive for right, 0
    /// when the cursor is there already. `cells` are the input's line from
    /// where the input starts, `cursor` and `click` indices into it (the
    /// cursor may be just past its end). Nil when the cursor or the click
    /// is not on the line: a click on the prompt before the input, or on
    /// another line of an input of many lines.
    ///
    /// The input ends at the first blank cell at or after the cursor, so a
    /// click past its end, on a right prompt too, goes to the end.
    public static func moves(cells: [Cell], cursor: Int, click: Int) -> Int? {
        guard (0...cells.count).contains(cursor), cells.indices.contains(click) else { return nil }
        let end = cells[cursor...].firstIndex(of: .blank) ?? cells.count
        return min(place(of: click, in: cells), place(of: end, in: cells)) - place(of: cursor, in: cells)
    }

    /// How many characters come before the cell `index`; a wide
    /// character's second cell is the character's own place.
    static func place(of index: Int, in cells: [Cell]) -> Int {
        var index = index
        if index < cells.count, cells[index] == .wideTail { index -= 1 }
        return cells[..<max(index, 0)].count { $0 == .text || $0 == .blank }
    }
}
