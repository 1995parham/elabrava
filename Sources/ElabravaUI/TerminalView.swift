import AppKit
import ElabravaCore

/// One terminal: the program on its pseudo terminal, the libghostty-vt
/// state, and the drawing of the grid with Core Text.
@MainActor
public final class TerminalView: NSView {
    var onTitle: ((String) -> Void)?
    var onNotification: ((String, String) -> Void)?
    var onExit: (() -> Void)?
    /// After the program's output reached the screen.
    var onChange: (() -> Void)?
    /// A program printed that macOS refused it a folder (`[folders] ask_again`).
    var onDenial: (() -> Void)?

    let settings: Settings
    private let environment: [String: String]
    private let command: String?
    private let directory: String?
    let terminal: Terminal
    var pty: Pty?
    let fonts: TerminalFonts
    let cell: CGSize
    /// The text an input method or a dead key composes, not yet typed.
    var markedText = NSMutableAttributedString()
    /// While `keyDown` runs `interpretKeyEvents`: the text it typed.
    var typedText: [String]?
    /// While `keyDown` runs `interpretKeyEvents`: whether AppKit gave the key
    /// a command (insertNewline:, moveUp:, …), so the key acts too.
    var keyCommanded = false
    /// The keys whose press went to the encoder: only they get a release.
    var pressedKeys = Set<UInt16>()
    private var denials = DenialWatch()
    /// The wheel, the clicks and the drag (`TerminalView+Pointer`).
    var pointer = PointerState()

    /// A terminal with the shell, or with `command` run by the shell
    /// (`-c`), in `directory` (the home folder when nil).
    public init(settings: Settings, environment: [String: String], command: String? = nil, directory: String? = nil) {
        self.settings = settings
        self.environment = environment
        self.command = command
        self.directory = directory
        fonts = TerminalFonts(family: settings.fontFamily, size: CGFloat(settings.fontSize))
        cell = fonts.cell
        terminal = Terminal(columns: 80, rows: 24, settings: settings)
        super.init(frame: .zero)
        terminal.onReply = { [weak self] in self?.pty?.write($0) }
        terminal.onTitle = { [weak self] in self?.onTitle?($0) }
        terminal.onNotification = { [weak self] in self?.onNotification?($0, $1) }
        terminal.onBell = { NSSound.beep() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    // MARK: The program

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, pty == nil else { return }
        let (columns, rows) = grid()
        terminal.resize(columns: columns, rows: rows, cellWidth: Int(cell.width), cellHeight: Int(cell.height))
        do {
            pty = try Pty(
                command: settings.shell, arguments: command.map { ["-c", $0] } ?? [], environment: environment,
                directory: directory ?? FileManager.default.homeDirectoryForCurrentUser.path, columns: columns, rows: rows,
                onOutput: { [weak self] data in
                    guard let self else { return }
                    terminal.write(data)
                    needsDisplay = true
                    onChange?()
                    if settings.askAgain, denials.feed(data, at: ProcessInfo.processInfo.systemUptime) { onDenial?() }
                },
                onExit: { [weak self] in self?.onExit?() })
        } catch {
            terminal.write("Elabrava could not start \(settings.shell): \(error)\r\n")
            needsDisplay = true
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let (columns, rows) = grid()
        terminal.resize(columns: columns, rows: rows, cellWidth: Int(cell.width), cellHeight: Int(cell.height))
        pty?.resize(columns: columns, rows: rows, width: columns * Int(cell.width), height: rows * Int(cell.height))
        needsDisplay = true
    }

    /// The columns and rows that fit inside the padding.
    private func grid() -> (Int, Int) {
        let padding = CGFloat(settings.padding)
        let columns = Int((bounds.width - 2 * padding) / cell.width)
        let rows = Int((bounds.height - 2 * padding - titlebarHeight) / cell.height)
        return (max(columns, 2), max(rows, 1))
    }

    /// The window's content goes under its transparent title bar; the text starts below it.
    var titlebarHeight: CGFloat {
        guard let window else { return 0 }
        return window.frame.height - window.contentLayoutRect.height
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        let screen = terminal.screen()
        NSColor(screen.background).setFill()
        bounds.fill()
        let origin = gridOrigin

        for (y, row) in screen.rows.enumerated() {
            let top = origin.y + CGFloat(y) * cell.height
            for (x, item) in row.enumerated() {
                guard let background = item.colors(on: screen.background).background else { continue }
                NSColor(background).setFill()
                CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height).fill()
            }
            let runs = Bidi.runs(row.map(\.text))
            if y < screen.selected.count, let columns = screen.selected[y] {
                for part in Bidi.visualColumns(columns, in: runs) { fillSelection(part, top: top, left: origin.x) }
            }
            for run in runs {
                if run.rightToLeft {
                    // One line, so the letters join and the words read from
                    // the right; its right edge is the run's last column. An
                    // icon keeps a space of one cell in the line and is drawn
                    // after it, on its own, fitted to its cells.
                    let text = NSMutableAttributedString()
                    var icons: [Int] = []
                    for x in run.columns {
                        let item = row[x]
                        let alone = fonts.drawsSymbol(item.text)
                        if alone { icons.append(x) }
                        text.append(
                            NSAttributedString(
                                string: alone || item.text.isEmpty ? " " : item.text,
                                attributes: attributes(item, color: glyphColor(item, on: screen.background))))
                    }
                    let width = text.size().width
                    let left = origin.x + CGFloat(run.columns.lowerBound) * cell.width
                    let scale = CGFloat(
                        Bidi.fit(width: Double(width), columns: run.columns.count, cellWidth: Double(cell.width)))
                    if abs(scale - 1) > 0.01, let context = NSGraphicsContext.current?.cgContext {
                        context.saveGState()
                        context.translateBy(x: left, y: top)
                        context.scaleBy(x: scale, y: 1)
                        text.draw(at: .zero)
                        context.restoreGState()
                    } else {
                        text.draw(at: CGPoint(x: left + CGFloat(run.columns.count) * cell.width - width, y: top))
                    }
                    for x in icons {
                        let item = row[x]
                        let column = Bidi.visualStart(x, width: item.wide ? 2 : 1, in: runs)
                        let place = CGRect(
                            x: origin.x + CGFloat(column) * cell.width, y: top, width: cell.width, height: cell.height)
                        drawGlyph(item, in: place, color: glyphColor(item, on: screen.background))
                    }
                } else {
                    for x in run.columns where !row[x].text.isEmpty {
                        let item = row[x]
                        let place = CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height)
                        let color = glyphColor(item, on: screen.background)
                        if drawBox(item, in: place, color: color) { continue }
                        drawGlyph(item, in: place, color: color)
                    }
                }
            }
            drawLines(row, top: top, left: origin.x, on: screen.background)
        }

        if let cursor = screen.cursor, window?.isKeyWindow == true {
            let place = CGRect(
                x: origin.x + CGFloat(cursor.column) * cell.width, y: origin.y + CGFloat(cursor.row) * cell.height,
                width: cell.width, height: cell.height)
            NSColor(settings.cursor).withAlphaComponent(0.75).setFill()
            place.fill()
            if screen.rows.indices.contains(cursor.row) {
                drawUnderCursor(screen.rows[cursor.row], column: cursor.column, in: place, on: screen.background)
            }
        }
        if let cursor = screen.cursor { drawMarkedText(at: origin, column: cursor.column, row: cursor.row) }
    }

    /// The top left of the grid: the padding, below the title bar.
    var gridOrigin: CGPoint { CGPoint(x: CGFloat(settings.padding), y: CGFloat(settings.padding) + titlebarHeight) }

    /// The face and the colour of a cell's grapheme. Bold Persian, which
    /// Vazir Code has no face for, gets a stroke of its own colour.
    func attributes(_ item: ElabravaCore.Cell, color: NSColor) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: fonts.font(bold: item.bold, italic: item.italic), .foregroundColor: color,
        ]
        if item.bold, fonts.strokesBold(item.text) {
            attributes[.strokeWidth] = Typeface.boldStroke
            attributes[.strokeColor] = color
        }
        return attributes
    }

    /// Draws the grapheme of a cell at the cell's top left: a cell outside
    /// a right-to-left run, or an icon inside one, at the column it shows at. An icon of the symbols font is fitted to its cells (`Typeface.symbolPlace`):
    /// the font's cascade shrinks it on macOS 27, and the scale here does
    /// where the cascade's matrix is ignored (macOS 26).
    func drawGlyph(_ item: ElabravaCore.Cell, in place: CGRect, color: NSColor) {
        let text = NSAttributedString(string: item.text, attributes: attributes(item, color: color))
        guard fonts.drawsSymbol(item.text), let context = NSGraphicsContext.current?.cgContext else {
            text.draw(at: place.origin)
            return
        }
        // `draw(at:)` puts the baseline one ascent below the point.
        let baseline = fonts.regular.ascender
        let icon = Typeface.symbolPlace(
            width: Double(text.size().width), columns: item.wide ? 2 : 1, cellWidth: Double(cell.width),
            cellHeight: Double(cell.height), baseline: Double(baseline), em: fonts.symbolEm)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: place.minX + CGFloat(icon.offset), y: place.minY + baseline - CGFloat(icon.lift))
        context.scaleBy(x: CGFloat(icon.scale), y: CGFloat(icon.scale))
        text.draw(at: CGPoint(x: 0, y: -baseline))
    }

    public override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        if window?.isKeyWindow == true { reportFocus(true) }
        return true
    }

    public override func resignFirstResponder() -> Bool {
        needsDisplay = true
        if window?.isKeyWindow == true { reportFocus(false) }
        return true
    }

    // MARK: Input

    @objc public func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        send(text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r"))
    }

    /// Text as typed: the program reads it as its input, and the viewport
    /// goes back to the bottom, where the program writes.
    func send(_ text: String) {
        if !terminal.isAtBottom {
            terminal.scrollToBottom()
            needsDisplay = true
        }
        pty?.write(Data(text.utf8))
    }

    // MARK: For the control socket

    /// The bottom of the screen, also while the person reads the history.
    var screen: Screen { terminal.activeScreen() }
    var title: String { terminal.title }
    var columns: Int { terminal.columns }
    var rows: Int { terminal.rowCount }
    var pid: Int32? { pty?.pid }

    /// Hangs up on the program, as when the window closes.
    func hangUp() {
        pty?.terminate()
    }
}
