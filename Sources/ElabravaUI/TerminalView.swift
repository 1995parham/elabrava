import AppKit
import Carbon.HIToolbox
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
        let origin = CGPoint(x: CGFloat(settings.padding), y: CGFloat(settings.padding) + titlebarHeight)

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
                    // the right; its right edge is the run's last column.
                    let text = NSMutableAttributedString()
                    for item in row[run.columns] {
                        text.append(
                            NSAttributedString(
                                string: item.text.isEmpty ? " " : item.text, attributes: attributes(item, on: screen.background)))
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
                } else {
                    for x in run.columns where !row[x].text.isEmpty {
                        let item = row[x]
                        let place = CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height)
                        if drawBox(item, in: place, color: glyphColor(item, on: screen.background)) { continue }
                        NSAttributedString(string: item.text, attributes: attributes(item, on: screen.background))
                            .draw(at: place.origin)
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
    }

    private func attributes(_ item: ElabravaCore.Cell, on screen: RGB) -> [NSAttributedString.Key: Any] {
        [.font: fonts.font(bold: item.bold, italic: item.italic), .foregroundColor: glyphColor(item, on: screen)]
    }

    public override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    // MARK: Input

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) { return super.keyDown(with: event) }
        if scrollKey(event) { return }
        if let special = Self.special[Int(event.keyCode)] {
            return send(special)
        }
        // Control and a letter by its place on the Latin layout, so ⌃C still
        // works with a Persian input source.
        if flags.contains(.control), let letter = Self.letters[Int(event.keyCode)], let control = Key.control(letter) {
            return send(control)
        }
        if let characters = event.characters, !characters.isEmpty { send(characters) }
    }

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

    /// The keys that send an escape sequence, by key code; the sequences are
    /// the core's `Key` table, which the control socket's `keys` also uses.
    private static let special: [Int: String] = [
        kVK_Return: Key.enter, kVK_ANSI_KeypadEnter: Key.enter, kVK_Delete: Key.backspace, kVK_Tab: Key.tab,
        kVK_Escape: Key.escape, kVK_LeftArrow: Key.left, kVK_RightArrow: Key.right, kVK_DownArrow: Key.down,
        kVK_UpArrow: Key.up, kVK_Home: Key.home, kVK_End: Key.end, kVK_PageUp: Key.pageUp, kVK_PageDown: Key.pageDown,
        kVK_ForwardDelete: Key.delete,
    ].mapValues(\.sequence)

    private static let letters: [Int: Character] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d", kVK_ANSI_E: "e", kVK_ANSI_F: "f",
        kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l",
        kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_Q: "q", kVK_ANSI_R: "r",
        kVK_ANSI_S: "s", kVK_ANSI_T: "t", kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x",
        kVK_ANSI_Y: "y", kVK_ANSI_Z: "z", kVK_ANSI_LeftBracket: "[", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_RightBracket: "]",
    ]
}
