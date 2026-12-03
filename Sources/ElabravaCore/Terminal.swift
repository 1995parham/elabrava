import Foundation
import GhosttyVt

/// One cell of the screen as the view draws it, with its colours resolved.
public struct Cell: Sendable, Equatable {
    /// The grapheme in the cell; empty for a blank cell and for the second
    /// half of a wide character.
    public var text: String
    public var foreground: RGB
    public var background: RGB?
    public var bold: Bool
    public var italic: Bool
}

/// What the view draws: the rows of the viewport, the cursor and the selection.
public struct Screen: Sendable, Equatable {
    public var rows: [[Cell]]
    public var background: RGB
    /// The cursor's column and row in the viewport, nil when it is hidden.
    public var cursor: (column: Int, row: Int)?
    /// The selected columns of each row, both ends included; nil for a row
    /// with no selected cell.
    public var selected: [ClosedRange<Int>?] = []

    /// The text of each row, blanks as spaces and the right end trimmed.
    public var lines: [String] {
        rows.map { row in
            String(row.map { $0.text.isEmpty ? " " : $0.text }.joined().reversed().drop { $0 == " " }.reversed())
        }
    }

    public static func == (lhs: Screen, rhs: Screen) -> Bool {
        lhs.rows == rhs.rows && lhs.background == rhs.background && lhs.selected == rhs.selected
            && lhs.cursor?.column == rhs.cursor?.column && lhs.cursor?.row == rhs.cursor?.row
    }
}

/// The terminal's state machine: libghostty-vt parses what a program writes
/// and keeps the grid; this class gives it to Swift. Use it from one thread.
public final class Terminal {
    /// Bytes the terminal answers with (a cursor report, a device query),
    /// for the program's input.
    public var onReply: ((Data) -> Void)?
    public var onTitle: ((String) -> Void)?
    /// An OSC 9 or OSC 777 request: the title (often empty) and the body.
    public var onNotification: ((String, String) -> Void)?
    public var onBell: (() -> Void)?

    public private(set) var columns: Int
    public private(set) var rowCount: Int
    /// The size of a cell in points, from the last `resize`.
    public private(set) var cellWidth = 1
    public private(set) var cellHeight = 1

    /// The library's terminal; the extensions in other files use it too.
    let terminal: GhosttyTerminal
    private let render: GhosttyRenderState
    private var rowIterator: GhosttyRenderStateRowIterator?
    private var cells: GhosttyRenderStateRowCells?
    /// The state of a click, a double click and a drag (`Terminal+Selection`).
    let gesture: GhosttySelectionGesture
    /// The encoders of what goes to a program that asked for the mouse (`Terminal+Mouse`).
    let mouseEncoder: GhosttyMouseEncoder
    let mouseEvent: GhosttyMouseEvent
    let keyEncoder: GhosttyKeyEncoder
    let keyEvent: GhosttyKeyEvent

    public init(columns: Int, rows: Int, settings: Settings = .standard) {
        var made: GhosttyTerminal?
        precondition(ghostty_terminal_new(nil, &made, UInt16(columns), UInt16(rows)) == GHOSTTY_SUCCESS && made != nil)
        terminal = made!
        var state: GhosttyRenderState?
        precondition(ghostty_render_state_new(nil, &state) == GHOSTTY_SUCCESS && state != nil)
        render = state!
        ghostty_render_state_row_iterator_new(nil, &rowIterator)
        ghostty_render_state_row_cells_new(nil, &cells)
        var gesture: GhosttySelectionGesture?
        precondition(ghostty_selection_gesture_new(nil, &gesture) == GHOSTTY_SUCCESS && gesture != nil)
        self.gesture = gesture!
        var mouseEncoder: GhosttyMouseEncoder?
        var mouseEvent: GhosttyMouseEvent?
        var keyEncoder: GhosttyKeyEncoder?
        var keyEvent: GhosttyKeyEvent?
        precondition(
            ghostty_mouse_encoder_new(nil, &mouseEncoder) == GHOSTTY_SUCCESS
                && ghostty_mouse_event_new(nil, &mouseEvent) == GHOSTTY_SUCCESS
                && ghostty_key_encoder_new(nil, &keyEncoder) == GHOSTTY_SUCCESS
                && ghostty_key_event_new(nil, &keyEvent) == GHOSTTY_SUCCESS)
        self.mouseEncoder = mouseEncoder!
        self.mouseEvent = mouseEvent!
        self.keyEncoder = keyEncoder!
        self.keyEvent = keyEvent!
        self.columns = columns
        self.rowCount = rows
        connect()
        apply(settings)
    }

    deinit {
        ghostty_key_event_free(keyEvent)
        ghostty_key_encoder_free(keyEncoder)
        ghostty_mouse_event_free(mouseEvent)
        ghostty_mouse_encoder_free(mouseEncoder)
        ghostty_selection_gesture_free(gesture, terminal)
        ghostty_render_state_row_cells_free(cells)
        ghostty_render_state_row_iterator_free(rowIterator)
        ghostty_render_state_free(render)
        ghostty_terminal_free(terminal)
    }

    /// Feeds what the program wrote.
    public func write(_ bytes: Data) {
        bytes.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            ghostty_terminal_vt_write(terminal, base, raw.count)
        }
    }

    public func write(_ text: String) { write(Data(text.utf8)) }

    public func resize(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        self.cellWidth = max(cellWidth, 1)
        self.cellHeight = max(cellHeight, 1)
        guard columns > 0, rows > 0, columns != self.columns || rows != rowCount else { return }
        ghostty_terminal_resize(terminal, UInt16(columns), UInt16(rows), UInt32(cellWidth), UInt32(cellHeight))
        self.columns = columns
        self.rowCount = rows
    }

    /// The title a program set with OSC 0 or OSC 2; empty when none did.
    public var title: String {
        var text = GhosttyString()
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_TITLE, &text) == GHOSTTY_SUCCESS,
            let pointer = text.ptr
        else { return "" }
        return String(decoding: UnsafeBufferPointer(start: pointer, count: text.len), as: UTF8.self)
    }

    /// The viewport now, with every colour resolved.
    public func screen() -> Screen {
        ghostty_render_state_update(render, terminal)
        var colors = GhosttyRenderStateColors()
        colors.size = MemoryLayout<GhosttyRenderStateColors>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors)
        var cursor = GhosttyRenderStateCursor()
        cursor.size = MemoryLayout<GhosttyRenderStateCursor>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
        let foreground = RGB(colors.foreground)

        var rows: [[Cell]] = []
        var selected: [ClosedRange<Int>?] = []
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rowIterator)
        while ghostty_render_state_row_iterator_next(rowIterator) {
            var range = GhosttyRenderStateRowSelection()
            range.size = MemoryLayout<GhosttyRenderStateRowSelection>.size
            let hasRange =
                ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_SELECTION, &range) == GHOSTTY_SUCCESS
            selected.append(hasRange ? Int(range.start_x)...Int(max(range.start_x, range.end_x)) : nil)
            ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cells)
            var row: [Cell] = []
            row.reserveCapacity(columns)
            while ghostty_render_state_row_cells_next(cells) {
                row.append(cell(default: foreground))
            }
            rows.append(row)
        }
        ghostty_render_state_clean(render)
        let shown = cursor.visible && cursor.viewport_has_value
        return Screen(
            rows: rows, background: RGB(colors.background),
            cursor: shown ? (Int(cursor.viewport_x), Int(cursor.viewport_y)) : nil, selected: selected)
    }

    private func cell(default foreground: RGB) -> Cell {
        var length: UInt32 = 0
        ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &length)
        var text = ""
        if length > 0 {
            var codepoints = [UInt32](repeating: 0, count: Int(length))
            codepoints.withUnsafeMutableBufferPointer { buffer in
                var out = GhosttyCodepointBuffer(ptr: buffer.baseAddress, cap: buffer.count, len: 0)
                ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &out)
            }
            text = String(String.UnicodeScalarView(codepoints.compactMap(Unicode.Scalar.init)))
        }
        var style = GhosttyStyle()
        ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style)
        var fg = GhosttyColorRgb()
        let hasForeground =
            ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg) == GHOSTTY_SUCCESS
        var bg = GhosttyColorRgb()
        let hasBackground =
            ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg) == GHOSTTY_SUCCESS
        // The bits of GhosttyStyleFlags (style.h); its macros do not reach Swift.
        let flags = UInt32(style.flags)
        return Cell(
            text: text, foreground: hasForeground ? RGB(fg) : foreground, background: hasBackground ? RGB(bg) : nil,
            bold: flags & 1 != 0, italic: flags & 2 != 0)
    }

    /// The palette and the default colours from the settings.
    private func apply(_ settings: Settings) {
        var foreground = GhosttyColorRgb(settings.foreground)
        var background = GhosttyColorRgb(settings.background)
        var cursor = GhosttyColorRgb(settings.cursor)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &foreground)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &background)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor)
        // The 256 colours: the library's, with the first 16 from the theme.
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        palette.withUnsafeMutableBytes { _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_PALETTE, $0.baseAddress) }
        for (index, color) in settings.palette.prefix(16).enumerated() { palette[index] = GhosttyColorRgb(color) }
        palette.withUnsafeBytes { _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, $0.baseAddress) }
        // The history: no byte limit (the library's default is one page), so
        // the line limit decides; zero lines keeps none.
        var bytes: UInt = settings.scrollback == 0 ? 0 : .max
        var lines = UInt(settings.scrollback)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &bytes)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines)
    }

    /// The library calls back with this object as its userdata, during `write`.
    private func connect() {
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
        let reply: GhosttyTerminalWritePtyFn = { _, userdata, data, length in
            guard let userdata, let data else { return }
            Terminal.from(userdata).onReply?(Data(bytes: data, count: length))
        }
        let title: GhosttyTerminalTitleChangedFn = { _, userdata in
            guard let userdata else { return }
            let terminal = Terminal.from(userdata)
            terminal.onTitle?(terminal.title)
        }
        let bell: GhosttyTerminalBellFn = { _, userdata in
            guard let userdata else { return }
            Terminal.from(userdata).onBell?()
        }
        let notify: GhosttyTerminalDesktopNotificationFn = { _, userdata, request in
            guard let userdata, let request else { return }
            Terminal.from(userdata).onNotification?(
                String(request.pointee.title), String(request.pointee.body))
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(reply, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_TITLE_CHANGED, unsafeBitCast(title, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_BELL, unsafeBitCast(bell, to: UnsafeRawPointer.self))
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, unsafeBitCast(notify, to: UnsafeRawPointer.self))
    }

    private static func from(_ userdata: UnsafeMutableRawPointer) -> Terminal {
        Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
    }
}

extension RGB {
    init(_ color: GhosttyColorRgb) { self.init(red: color.r, green: color.g, blue: color.b) }
}

extension GhosttyColorRgb {
    init(_ color: RGB) { self.init(r: color.red, g: color.green, b: color.blue) }
}

extension String {
    /// A borrowed library string, copied.
    init(_ text: GhosttyString) {
        guard let pointer = text.ptr else {
            self = ""
            return
        }
        self = String(decoding: UnsafeBufferPointer(start: pointer, count: text.len), as: UTF8.self)
    }
}
