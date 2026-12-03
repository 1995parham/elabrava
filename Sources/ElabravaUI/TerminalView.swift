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
    private(set) var pty: Pty?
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
    private var titlebarHeight: CGFloat {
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
                guard let background = item.background else { continue }
                NSColor(background).setFill()
                CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height).fill()
            }
            for run in Bidi.runs(row.map(\.text)) {
                if run.rightToLeft {
                    // One line, so the letters join and the words read from
                    // the right; its right edge is the run's last column.
                    let text = NSMutableAttributedString()
                    for item in row[run.columns] {
                        text.append(NSAttributedString(string: item.text.isEmpty ? " " : item.text, attributes: attributes(item)))
                    }
                    let width = text.size().width
                    let right = origin.x + CGFloat(run.columns.upperBound) * cell.width
                    text.draw(at: CGPoint(x: right - width, y: top))
                } else {
                    for x in run.columns where !row[x].text.isEmpty {
                        let item = row[x]
                        NSAttributedString(string: item.text, attributes: attributes(item))
                            .draw(at: CGPoint(x: origin.x + CGFloat(x) * cell.width, y: top))
                    }
                }
            }
        }

        if let cursor = screen.cursor, window?.isKeyWindow == true {
            NSColor(settings.cursor).withAlphaComponent(0.75).setFill()
            CGRect(
                x: origin.x + CGFloat(cursor.column) * cell.width, y: origin.y + CGFloat(cursor.row) * cell.height,
                width: cell.width, height: cell.height
            ).fill()
        }
        if let cursor = screen.cursor { drawMarkedText(at: origin, column: cursor.column, row: cursor.row) }
    }

    /// The top left of the grid: the padding, below the title bar.
    var gridOrigin: CGPoint { CGPoint(x: CGFloat(settings.padding), y: CGFloat(settings.padding) + titlebarHeight) }

    /// The view as it is drawn now, as a PNG file.
    func snapshot(to url: URL) {
        guard let picture = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func attributes(_ item: ElabravaCore.Cell) -> [NSAttributedString.Key: Any] {
        [.font: fonts.font(bold: item.bold, italic: item.italic), .foregroundColor: NSColor(item.foreground)]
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

    /// Text as typed: the program reads it as its input.
    func send(_ text: String) {
        pty?.write(Data(text.utf8))
    }

    // MARK: For the control socket

    var screen: Screen { terminal.screen() }
    var title: String { terminal.title }
    var columns: Int { terminal.columns }
    var rows: Int { terminal.rowCount }
    var pid: Int32? { pty?.pid }

    /// Hangs up on the program, as when the window closes.
    func hangUp() {
        pty?.terminate()
    }
}
