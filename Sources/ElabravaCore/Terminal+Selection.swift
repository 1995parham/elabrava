import Foundation
import GhosttyVt

/// The selection: libghostty-vt keeps it as the terminal's own, with its
/// ends tracked, so it stays on the same text while output arrives and the
/// text scrolls. Its gesture tells a click from a double and a triple click
/// and selects by cell, word or line; its formatter gives the text in the
/// order the program wrote it, so Persian copies in logical order.
extension Terminal {
    /// A press of the left button: a single click clears the selection and
    /// starts one; a double click selects the word, a triple click the line.
    /// `time` is the event's time in seconds and `interval` the longest time
    /// between the clicks of a double click.
    public func pressSelection(at location: GridLocation, time: TimeInterval, interval: TimeInterval) {
        let location = logical(location)
        guard var ref = viewportRef(location) else { return }
        var position = surface(location)
        var nanoseconds = UInt64(max(time, 0) * 1e9)
        var repeatInterval = UInt64(max(interval, 0) * 1e9)
        let selection = gestureEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_PRESS) { event in
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, &ref)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, &position)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_TIME_NS, &nanoseconds)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_INTERVAL_NS, &repeatInterval)
        }
        install(selection)
    }

    /// The pointer moved with the button down: the selection runs from the
    /// press to here, by the cells, words or lines the press chose. Returns
    /// the way the viewport should scroll while the button stays down:
    /// negative up, positive down, 0 when the pointer is inside the grid.
    @discardableResult
    public func dragSelection(to location: GridLocation) -> Int {
        let location = logical(location)
        guard var ref = viewportRef(location) else { return 0 }
        var position = surface(location)
        var geometry = gestureGeometry
        let selection = gestureEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_DRAG) { event in
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, &ref)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, &position)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_GEOMETRY, &geometry)
        }
        if let selection { install(selection) }
        return autoscrollDirection
    }

    /// One step of the scroll while a drag is past the top or the bottom:
    /// the viewport moves one row and the selection follows. Returns the
    /// way it goes on, as `dragSelection` does; 0 means stop the timer.
    @discardableResult
    public func autoscrollSelection(at location: GridLocation) -> Int {
        let location = logical(location)
        let cell = location.cell(columns: columns, rows: rowCount)
        var viewport = GhosttyPointCoordinate(x: UInt16(cell.column), y: UInt32(cell.row))
        var position = surface(location)
        var geometry = gestureGeometry
        let selection = gestureEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_AUTOSCROLL_TICK) { event in
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_VIEWPORT, &viewport)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, &position)
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_GEOMETRY, &geometry)
        }
        if let selection { install(selection) }
        return autoscrollDirection
    }

    /// The button went up.
    public func releaseSelection(at location: GridLocation) {
        let location = logical(location)
        guard var ref = viewportRef(location) else { return }
        _ = gestureEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_RELEASE) { event in
            ghostty_selection_gesture_event_set(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, &ref)
        }
    }

    /// The word at `location`, as a double click selects it: a double tap
    /// on a touch screen, which has no click times of its own. Clicks
    /// before it do not make it a triple click.
    public func selectWord(at location: GridLocation) {
        clearSelection()
        for _ in 0..<2 {
            pressSelection(at: location, time: 0, interval: 1)
            releaseSelection(at: location)
        }
    }

    /// A Shift-click: the selection grows or shrinks to the cell, as
    /// `SelectionRange.extended(to:)` says. With no selection it selects
    /// that one cell. Returns the end that stays, the anchor for a drag
    /// with the button still down (`extendSelection(from:to:)`).
    @discardableResult
    public func extendSelection(to location: GridLocation) -> GridPoint? {
        let location = logical(location)
        guard let clicked = viewportRef(location).flatMap(screenPoint) else { return nil }
        let range = selectionRange.map { $0.extended(to: clicked) } ?? SelectionRange(start: clicked, end: clicked)
        select(range)
        return range.start
    }

    /// A drag after a Shift-click: the selection runs from the anchor that
    /// click kept to the cell under the pointer, so the anchor stays put
    /// when the pointer crosses it.
    public func extendSelection(from anchor: GridPoint, to location: GridLocation) {
        let location = logical(location)
        guard let point = viewportRef(location).flatMap(screenPoint) else { return }
        select(SelectionRange(start: anchor, end: point))
    }

    /// Every cell the screen keeps, the history included.
    public func selectAll() {
        var selection = GhosttySelection()
        guard ghostty_terminal_select_all(terminal, &selection) == GHOSTTY_SUCCESS else { return }
        install(selection)
    }

    public func clearSelection() {
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nil)
        ghostty_selection_gesture_reset(gesture, terminal)
    }

    /// The selection by its two ends in the whole screen; nil when there is none.
    public var selectionRange: SelectionRange? {
        guard let selection = currentSelection,
            let start = screenPoint(selection.start), let end = screenPoint(selection.end)
        else { return nil }
        return SelectionRange(start: start, end: end)
    }

    /// Selects from one cell of the whole screen to another, both included.
    public func select(_ range: SelectionRange) {
        var selection = GhosttySelection()
        guard let start = screenRef(range.start), let end = screenRef(range.end) else { return }
        selection.start = start
        selection.end = end
        install(selection)
    }

    /// The selected text as the program wrote it: lines that only wrapped
    /// are joined, spaces at the ends of lines dropped, and right-to-left
    /// text kept in logical order. Nil when nothing is selected.
    public var selectedText: String? {
        guard let selection = currentSelection else { return nil }
        return formattedText(selection)
    }

    /// The text of `selection` as Copy gives it, from the library's
    /// formatter with unwrap and trim on: rows that only wrapped are
    /// joined, spaces at the ends of lines dropped, right-to-left text in
    /// logical order. Nil when the formatter fails.
    func formattedText(_ selection: GhosttySelection) -> String? {
        var selection = selection
        var formatter: GhosttyFormatter?
        guard ghostty_formatter_terminal_new(nil, &formatter, terminal) == GHOSTTY_SUCCESS, let formatter else {
            return nil
        }
        defer { ghostty_formatter_free(formatter) }
        var on = true
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &on)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &on)
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection)
        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard ghostty_formatter_format_alloc(formatter, nil, &bytes, &length) == GHOSTTY_SUCCESS else { return nil }
        defer { ghostty_free(nil, bytes, length) }
        guard let bytes else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: length), as: UTF8.self)
    }

    // MARK: The library's types

    private var currentSelection: GhosttySelection? {
        var selection = GhosttySelection()
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_SELECTION, &selection) == GHOSTTY_SUCCESS else {
            return nil
        }
        return selection
    }

    /// Makes a selection the terminal's own, which tracks its ends.
    private func install(_ selection: GhosttySelection?) {
        guard var selection else {
            ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nil)
            return
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SELECTION, &selection)
    }

    /// Applies one gesture event; the selection it makes, if any.
    private func gestureEvent(
        _ type: GhosttySelectionGestureEventType, _ configure: (GhosttySelectionGestureEvent) -> Void
    ) -> GhosttySelection? {
        var made: GhosttySelectionGestureEvent?
        guard ghostty_selection_gesture_event_new(nil, &made, type) == GHOSTTY_SUCCESS, let event = made else { return nil }
        defer { ghostty_selection_gesture_event_free(event) }
        configure(event)
        var selection = GhosttySelection()
        guard ghostty_selection_gesture_event(gesture, terminal, event, &selection) == GHOSTTY_SUCCESS else { return nil }
        return selection
    }

    private var autoscrollDirection: Int {
        var direction = GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_NONE
        ghostty_selection_gesture_get(gesture, terminal, GHOSTTY_SELECTION_GESTURE_DATA_AUTOSCROLL, &direction)
        switch direction {
        case GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_UP: return -1
        case GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_DOWN: return 1
        default: return 0
        }
    }

    /// The gesture's surface: a cell is `cellWidth` by `cellHeight` from the
    /// last resize, with no padding, since a location is already in cells.
    private var gestureGeometry: GhosttySelectionGestureGeometry {
        GhosttySelectionGestureGeometry(
            columns: UInt32(columns), cell_width: UInt32(cellWidth), padding_left: 0,
            screen_height: UInt32(rowCount * cellHeight))
    }

    private func surface(_ location: GridLocation) -> GhosttySurfacePosition {
        GhosttySurfacePosition(x: location.x * Double(cellWidth), y: location.y * Double(cellHeight))
    }

    /// A place on the screen as a place in the program's columns: the
    /// view draws a right-to-left run in another order (`Bidi`), so a place
    /// inside one goes back through the run's layout as the view drew it
    /// (`runLayouts`), or through a mirror when there is none.
    func logical(_ location: GridLocation) -> GridLocation {
        let row = location.cell(columns: columns, rows: rowCount).row
        let texts = (0..<columns).map { column in
            ref(GHOSTTY_POINT_TAG_VIEWPORT, column: column, row: row).map(graphemes) ?? ""
        }
        let runs = Bidi.runs(texts)
        guard runs.contains(where: \.rightToLeft) else { return location }
        let layouts = runLayouts?(row, texts) ?? []
        return GridLocation(x: Bidi.logicalX(location.x, in: runs, layouts: layouts), y: location.y)
    }

    func graphemes(_ ref: GhosttyGridRef) -> String {
        var ref = ref
        var codepoints = [UInt32](repeating: 0, count: 8)
        var count = 0
        var result = ghostty_grid_ref_graphemes(&ref, &codepoints, codepoints.count, &count)
        if result == GHOSTTY_OUT_OF_SPACE {
            codepoints = [UInt32](repeating: 0, count: count)
            result = ghostty_grid_ref_graphemes(&ref, &codepoints, codepoints.count, &count)
        }
        guard result == GHOSTTY_SUCCESS else { return "" }
        return String(String.UnicodeScalarView(codepoints.prefix(count).compactMap(Unicode.Scalar.init)))
    }

    func viewportRef(_ location: GridLocation) -> GhosttyGridRef? {
        let cell = location.cell(columns: columns, rows: rowCount)
        return ref(GHOSTTY_POINT_TAG_VIEWPORT, column: cell.column, row: cell.row)
    }

    private func screenRef(_ point: GridPoint) -> GhosttyGridRef? {
        ref(GHOSTTY_POINT_TAG_SCREEN, column: point.column, row: point.row)
    }

    /// The library's point for a cell; nil for a negative column or row.
    func point(_ tag: GhosttyPointTag, column: Int, row: Int) -> GhosttyPoint? {
        guard column >= 0, row >= 0 else { return nil }
        var point = GhosttyPoint()
        point.tag = tag
        point.value.coordinate = GhosttyPointCoordinate(x: UInt16(column), y: UInt32(row))
        return point
    }

    func ref(_ tag: GhosttyPointTag, column: Int, row: Int) -> GhosttyGridRef? {
        guard let point = point(tag, column: column, row: row) else { return nil }
        var ref = GhosttyGridRef()
        guard ghostty_terminal_grid_ref(terminal, point, &ref) == GHOSTTY_SUCCESS else { return nil }
        return ref
    }

    func screenPoint(_ ref: GhosttyGridRef) -> GridPoint? {
        var ref = ref
        var coordinate = GhosttyPointCoordinate()
        guard ghostty_terminal_point_from_grid_ref(terminal, &ref, GHOSTTY_POINT_TAG_SCREEN, &coordinate) == GHOSTTY_SUCCESS
        else { return nil }
        return GridPoint(column: Int(coordinate.x), row: Int(coordinate.y))
    }
}
