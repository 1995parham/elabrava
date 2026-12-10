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
    /// SGR 2: the glyph and its lines are drawn at `Cell.faintOpacity`.
    public var faint = false
    /// SGR 5 and 6: kept, and drawn as steady text.
    public var blink = false
    /// SGR 7: the foreground and the background change places.
    public var inverse = false
    /// SGR 8: the glyph is not drawn; its lines are.
    public var invisible = false
    /// SGR 9.
    public var strikethrough = false
    /// SGR 53.
    public var overline = false
    /// SGR 4, 4:n and 21.
    public var underline = Underline.none
    /// SGR 58; nil draws the underline in the foreground colour.
    public var underlineColor: RGB?
    /// The terminal gives the character two columns; the next cell is its
    /// second half.
    public var wide = false

    /// The opacity of faint text.
    public static let faintOpacity = 0.5

    /// The colours to draw the cell with, `inverse` applied. A nil
    /// background is the screen's own, which is `screen`.
    public func colors(on screen: RGB) -> (foreground: RGB, background: RGB?) {
        inverse ? (background ?? screen, foreground) : (foreground, background)
    }

    /// The colour of the glyph under a block cursor of colour `cursor`: the
    /// cell's background as drawn, or black or white, whichever reads
    /// better, when that background is too close to the cursor's colour (a
    /// contrast under `Cell.cursorTextContrast`), as a program's OSC 12 can
    /// make it.
    public func cursorText(on screen: RGB, cursor: RGB) -> RGB {
        let background = colors(on: screen).background ?? screen
        guard background.contrast(with: cursor) < Cell.cursorTextContrast else { return background }
        let black = RGB(red: 0, green: 0, blue: 0)
        let white = RGB(red: 255, green: 255, blue: 255)
        return black.contrast(with: cursor) >= white.contrast(with: cursor) ? black : white
    }

    /// The least contrast (WCAG 2) of the glyph under a block cursor with
    /// the cursor, below which it is drawn in black or white instead.
    public static let cursorTextContrast = 3.0
}

/// The underline styles of SGR 4:n, as `GhosttySgrUnderline` numbers them.
public enum Underline: Int, Sendable, Equatable {
    case none = 0
    case single = 1
    case double = 2
    case curly = 3
    case dotted = 4
    case dashed = 5
}

/// The bits of `GhosttyStyleFlags` (style.h). Its `GHOSTTY_STYLE_FLAG_*`
/// macros are casts, so they do not reach Swift.
enum StyleFlag {
    static let bold: UInt16 = 1 << 0
    static let italic: UInt16 = 1 << 1
    static let faint: UInt16 = 1 << 2
    static let blink: UInt16 = 1 << 3
    static let inverse: UInt16 = 1 << 4
    static let invisible: UInt16 = 1 << 5
    static let strikethrough: UInt16 = 1 << 6
    static let overline: UInt16 = 1 << 7
    /// Bits 8 to 10 hold the underline style, a `GhosttySgrUnderline`.
    static let underlineShift: UInt16 = 8
    static let underlineMask: UInt16 = 0x7 << underlineShift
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
    /// The cursor's shape, as `[cursor]` or the program (DECSCUSR) set it.
    public var cursorShape = CursorShape.block
    /// The cursor blinks, as `[cursor]` or the program set it.
    public var cursorBlinks = false
    /// The cursor's colour: the one a program set (OSC 12) until it resets
    /// it (OSC 112), else the theme's. Nil when the library has none.
    public var cursorColor: RGB?

    /// Where the cursor shows, to the cell: its row, and its column mirrored
    /// inside a right-to-left run (`Bidi.visualColumn`). The view puts the
    /// block, the text being composed and the input method's window on the
    /// cursor's letter as the run's line draws it (`Bidi.span`).
    public var cursorPlace: (column: Int, row: Int)? {
        guard let cursor else { return nil }
        let row = rows.indices.contains(cursor.row) ? rows[cursor.row] : []
        return (Bidi.visualColumn(cursor.column, in: Bidi.runs(row.map(\.text))), cursor.row)
    }

    /// The text of each row, blanks as spaces and the right end trimmed.
    public var lines: [String] {
        rows.map { row in
            String(row.map { $0.text.isEmpty ? " " : $0.text }.joined().reversed().drop { $0 == " " }.reversed())
        }
    }

    public static func == (lhs: Screen, rhs: Screen) -> Bool {
        lhs.rows == rhs.rows && lhs.background == rhs.background && lhs.selected == rhs.selected
            && lhs.cursorColor == rhs.cursorColor && lhs.cursor?.column == rhs.cursor?.column
            && lhs.cursor?.row == rhs.cursor?.row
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
    /// A step of a command that the shell reports (OSC 133; `Terminal+Shell`).
    public var onPrompt: ((PromptEvent) -> Void)?
    /// The shell's folder changed (OSC 7): the new `folder`, nil when cleared.
    public var onFolder: ((String?) -> Void)?
    /// A progress report (OSC 9;4; `Terminal+Progress`).
    public var onProgress: ((ProgressReport) -> Void)?
    /// A program status report (OSC 7501; `Terminal+AgentStatus`).
    public var onAgentStatus: ((AgentReport) -> Void)?
    /// The tmux pane the next program status report comes from (OSC 7502;
    /// `PaneReport`), which libghostty-vt hands to the unknown sequence
    /// callback (`Terminal+TabColor`).
    public var onPaneReport: ((String) -> Void)?
    /// The tab colour a program set with OSC 6 (`Terminal+TabColor`); nil
    /// before one and after a reset to the default.
    public internal(set) var tabColor: RGB?
    /// `tabColor` changed.
    public var onTabColor: ((RGB?) -> Void)?
    /// The layouts of a viewport row's right-to-left runs as the view drew
    /// them (`Bidi.Layout`), given the row and the text of its cells; none
    /// for a row it did not draw with that text, which is then mirrored.
    /// The pointer goes through them (`logical`).
    public var runLayouts: ((_ row: Int, _ texts: [String]) -> [Bidi.Layout])?
    /// A program began (true) or ended (false) a render hold with
    /// synchronized output, mode 2026 (`Terminal+Hold`).
    public var onRenderHold: ((Bool) -> Void)?
    /// Whether a render hold lasts now.
    public internal(set) var isHeld = false
    /// A program wrote the clipboard and the settings allow it: the text,
    /// or nil to empty it (`Terminal+Clipboard`).
    public var onCopy: ((String?) -> Void)?
    /// The pasteboard's text, for a program's read that the settings allow.
    public var readPasteboard: (() -> String?)?
    /// An OSC 52 read waits for the person (`[clipboard] read = "ask"`);
    /// send `answer` of the request when they decide.
    public var onClipboardRead: ((Clipboard.ReadRequest) -> Void)?
    /// The `[clipboard]` settings for a program's requests.
    public var clipboard = Settings.defaults.clipboard
    /// `[links] rules`: text that becomes a link to the URL its rule builds.
    public var linkRules: [LinkRule] = []

    public private(set) var columns: Int
    public private(set) var rowCount: Int
    /// The size of a cell in the pixels the terminal reports and places
    /// images with (device pixels in the app; `pixels(points:scale:)`),
    /// from the last `resize`.
    public private(set) var cellWidth = 1
    public private(set) var cellHeight = 1

    /// The library's terminal; the extensions in other files use it too.
    let terminal: GhosttyTerminal
    /// The key encoder of every key the program gets: the keyboard, the
    /// control socket's `keys` and the wheel on the alternate screen.
    let keys = KeyEncoder()
    /// The render state of the last `screen()`; its image list is read in `Terminal+Images`.
    let render: GhosttyRenderState
    /// The image list and the images' pixels between frames (`Terminal+Images`).
    let imageState = ImageState()
    private var rowIterator: GhosttyRenderStateRowIterator?
    private var cells: GhosttyRenderStateRowCells?
    /// The state of a click, a double click and a drag (`Terminal+Selection`).
    let gesture: GhosttySelectionGesture
    /// The encoder of what goes to a program that asked for the mouse (`Terminal+Scroll`).
    let mouseEncoder: GhosttyMouseEncoder
    let mouseEvent: GhosttyMouseEvent
    /// The 256 colours of the last `screen()`, for the underline colour.
    private var palette: [RGB] = []
    /// While a read waits for the person: the library's answer, held back.
    var heldAnswer: Data?
    /// The last `[cursor]`, and whether the alternate screen showed when it
    /// last applied (`Terminal+Cursor`).
    var cursorOptions = Settings.defaults.cursorOptions
    var cursorOnAlternate = false
    /// Light or dark, for a program that asks (`Terminal+ColorScheme`).
    var scheme = ColorScheme.dark
    /// The host of the last folder from a server, and whether the title is
    /// one that the server's shell left (`Terminal+Shell`).
    var serverHost: String?
    var titleLeft = false

    public init(columns: Int, rows: Int, settings: Settings = .standard) {
        _ = Terminal.installDecoder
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
        precondition(
            ghostty_mouse_encoder_new(nil, &mouseEncoder) == GHOSTTY_SUCCESS
                && ghostty_mouse_event_new(nil, &mouseEvent) == GHOSTTY_SUCCESS)
        self.mouseEncoder = mouseEncoder!
        self.mouseEvent = mouseEvent!
        self.columns = columns
        self.rowCount = rows
        connect()
        apply(settings)
    }

    deinit {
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
        followCursorDefaults()
    }

    public func write(_ text: String) { write(Data(text.utf8)) }

    public func resize(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        // A new font size can keep the grid and change only the cell's pixels.
        let sameCell = max(cellWidth, 1) == self.cellWidth && max(cellHeight, 1) == self.cellHeight
        self.cellWidth = max(cellWidth, 1)
        self.cellHeight = max(cellHeight, 1)
        guard columns > 0, rows > 0, columns != self.columns || rows != rowCount || !sameCell else { return }
        ghostty_terminal_resize(terminal, UInt16(columns), UInt16(rows), UInt32(cellWidth), UInt32(cellHeight))
        self.columns = columns
        self.rowCount = rows
    }

    /// The title a program set with OSC 0 or OSC 2; empty when none did,
    /// and when a shell on a server set it and a folder of this Mac came
    /// after it (`Terminal+Shell`).
    public var title: String {
        guard !titleLeft else { return "" }
        return programTitle
    }

    /// The title as the program set it.
    var programTitle: String {
        var text = GhosttyString()
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_TITLE, &text) == GHOSTTY_SUCCESS,
            let pointer = text.ptr
        else { return "" }
        return String(decoding: UnsafeBufferPointer(start: pointer, count: text.len), as: UTF8.self)
    }

    /// The viewport now, with every colour resolved.
    /// The rows of the screen that changed since the last `screen()`: none,
    /// some (by row from the top), or all of them (a scroll, a resize, a
    /// new palette). The view redraws only these rows. It reads the state
    /// without consuming it, so `screen()` still sees the same change.
    public enum Changed: Equatable, Sendable {
        case none
        case rows([Int])
        case all
    }

    public func changedRows() -> Changed {
        ghostty_render_state_update(render, terminal)
        var dirty = GHOSTTY_RENDER_STATE_DIRTY_FALSE
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty)
        switch dirty {
        case GHOSTTY_RENDER_STATE_DIRTY_FALSE: return .none
        case GHOSTTY_RENDER_STATE_DIRTY_PARTIAL: break
        default: return .all
        }
        var rows: [Int] = []
        var y: UInt16 = 0
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rowIterator)
        while ghostty_render_state_row_iterator_next_dirty(rowIterator, &y) { rows.append(Int(y)) }
        return .rows(rows)
    }

    /// The cursor's row on the screen at the last update (`changedRows` or
    /// `screen`), or nil when it is hidden or scrolled out of view.
    public var cursorRow: Int? {
        var cursor = GhosttyRenderStateCursor()
        cursor.size = MemoryLayout<GhosttyRenderStateCursor>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
        return cursor.visible && cursor.viewport_has_value ? Int(cursor.viewport_y) : nil
    }

    public func screen() -> Screen {
        ghostty_render_state_update(render, terminal)
        var colors = GhosttyRenderStateColors()
        colors.size = MemoryLayout<GhosttyRenderStateColors>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors)
        var cursor = GhosttyRenderStateCursor()
        cursor.size = MemoryLayout<GhosttyRenderStateCursor>.size
        ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
        let foreground = RGB(colors.foreground)
        palette = withUnsafeBytes(of: colors.palette) { Array($0.bindMemory(to: GhosttyColorRgb.self)).map(RGB.init) }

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
            cursor: shown ? (Int(cursor.viewport_x), Int(cursor.viewport_y)) : nil, selected: selected,
            cursorShape: CursorShape(cursor.visual_style), cursorBlinks: cursor.blinking,
            cursorColor: colors.cursor_has_value ? RGB(colors.cursor) : nil)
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
        var raw = GhosttyCell()
        var width = GHOSTTY_CELL_WIDE_NARROW
        if ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) == GHOSTTY_SUCCESS {
            ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &width)
        }
        let flags = UInt16(style.flags)
        return Cell(
            text: text, foreground: hasForeground ? RGB(fg) : foreground, background: hasBackground ? RGB(bg) : nil,
            bold: flags & StyleFlag.bold != 0, italic: flags & StyleFlag.italic != 0, faint: flags & StyleFlag.faint != 0,
            blink: flags & StyleFlag.blink != 0, inverse: flags & StyleFlag.inverse != 0,
            invisible: flags & StyleFlag.invisible != 0, strikethrough: flags & StyleFlag.strikethrough != 0,
            overline: flags & StyleFlag.overline != 0,
            underline: Underline(rawValue: Int((flags & StyleFlag.underlineMask) >> StyleFlag.underlineShift)) ?? .single,
            underlineColor: color(style.underline_color), wide: width == GHOSTTY_CELL_WIDE_WIDE)
    }

    /// A colour of a style: nil when unset, a palette colour looked up.
    private func color(_ color: GhosttyStyleColor) -> RGB? {
        switch Int(color.tag) {
        case Int(GHOSTTY_STYLE_COLOR_RGB.rawValue): RGB(color.value.rgb)
        case Int(GHOSTTY_STYLE_COLOR_PALETTE.rawValue):
            palette.indices.contains(Int(color.value.palette)) ? palette[Int(color.value.palette)] : nil
        default: nil
        }
    }

    /// The default colours and the first 16 of the palette, from the theme.
    /// The library keeps a colour a program set (OSC 4, 10, 11) apart from
    /// the defaults, so it stays.
    public func apply(_ theme: Theme) {
        var foreground = GhosttyColorRgb(theme.foreground)
        var background = GhosttyColorRgb(theme.background)
        var cursor = GhosttyColorRgb(theme.cursor)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &foreground)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &background)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor)
        // The 256 colours: the library's, with the first 16 from the theme.
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        palette.withUnsafeMutableBytes {
            _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_PALETTE_DEFAULT, $0.baseAddress)
        }
        for (index, color) in theme.palette.prefix(16).enumerated() { palette[index] = GhosttyColorRgb(color) }
        palette.withUnsafeBytes { _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, $0.baseAddress) }
    }

    /// The colours, the history's limit and the images from the settings.
    private func apply(_ settings: Settings) {
        apply(settings.theme)
        scheme = settings.colorScheme
        clipboard = settings.clipboard
        linkRules = settings.linkRules
        // The history: no byte limit (the library's default is one page), so
        // the line limit decides; zero lines keeps none.
        var bytes: UInt = settings.scrollback == 0 ? 0 : .max
        var lines = UInt(settings.scrollback)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &bytes)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines)
        apply(settings.images)
        apply(settings.cursorOptions)
        apply(settings.agentStatus)
    }

    /// The library calls back with this object as its userdata, during `write`.
    private func connect() {
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
        let reply: GhosttyTerminalWritePtyFn = { _, userdata, data, length in
            guard let userdata, let data else { return }
            let terminal = Terminal.from(userdata)
            let bytes = Data(bytes: data, count: length)
            if terminal.heldAnswer != nil {
                terminal.heldAnswer?.append(bytes)
            } else {
                terminal.onReply?(bytes)
            }
        }
        let title: GhosttyTerminalTitleChangedFn = { _, userdata in
            guard let userdata else { return }
            let terminal = Terminal.from(userdata)
            terminal.titleLeft = false
            terminal.onTitle?(terminal.title)
        }
        let bell: GhosttyTerminalBellFn = { _, userdata in
            guard let userdata else { return }
            Terminal.from(userdata).onBell?()
        }
        let notify: GhosttyTerminalDesktopNotificationFn = { _, userdata, request in
            guard let userdata, let request else { return }
            Terminal.from(userdata).onNotification?(
                ProgramText.cleaned(String(request.pointee.title)), ProgramText.cleaned(String(request.pointee.body)))
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(reply, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_TITLE_CHANGED, unsafeBitCast(title, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_BELL, unsafeBitCast(bell, to: UnsafeRawPointer.self))
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, unsafeBitCast(notify, to: UnsafeRawPointer.self))
        connectShell()
        connectProgress()
        connectClipboard()
        connectRenderHold()
        connectSize()
        connectColorScheme()
        clusterGraphemes()
        connectIdentity()
        connectTabColor()
    }

    /// The `Terminal` a callback's `userdata` names (`GHOSTTY_TERMINAL_OPT_USERDATA`).
    static func from(_ userdata: UnsafeMutableRawPointer) -> Terminal {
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
