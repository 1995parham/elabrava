import AppKit
import ElabravaCore

/// One terminal: the program on its pseudo terminal, the libghostty-vt
/// state, and the drawing of the grid with Core Text.
@MainActor
public final class TerminalView: NSView {
    var onTitle: ((String) -> Void)?
    /// The tab's icon (`TabIcon`), or nil for none.
    /// The tab's icon and its tooltip (`[tab_colors] icons`); nil takes them away.
    var onTabIcon: ((TabIcon?, String?) -> Void)?
    /// The exit status of the last command, when it failed; nil from the
    /// next command's start (the tab's icon shows it).
    var failedCommand: Int32?
    /// Output came while the tab was behind the selected one; false when
    /// the tab is selected again (the tab's icon shows it).
    var newOutput = false
    var onNotification: ((String, String) -> Void)?
    /// A program status notice (OSC 7501) with the tmux pane its record
    /// came for, so a click shows it, the token of the permission request
    /// (`ask`) its Allow and Deny answer, whether it offers Always Allow
    /// and the record's state; true when the notice goes. Nil gives it to
    /// `onNotification`.
    var onAgentNotification:
        (
            (_ title: String, _ body: String, _ pane: String?, _ ask: String?, _ offersAlways: Bool, _ state: AgentReport.State)
                -> Bool
        )?
    /// A permission request ended without a click: its notification goes.
    var onAskEnded: ((_ ask: String) -> Void)?
    var onExit: (() -> Void)?
    /// After the program's output reached the screen, or its status
    /// (OSC 7501) changed.
    var onChange: (() -> Void)?
    /// For the tests: draws the cursor as in the key window (true) or as in
    /// a window behind (false), whatever the window is; nil follows it.
    var drawsCursor: Bool?
    /// The cursor's blink (`TerminalView+Cursor`).
    var cursorBlink = CursorBlinkState()
    /// A program printed that macOS refused it a folder (`[folders] ask_again`).
    var onDenial: (() -> Void)?

    /// The settings it shows; `apply(_:)` changes them while it runs.
    var settings: Settings
    private let environment: [String: String]
    private let command: String?
    private let directory: String?
    let terminal: Terminal
    var pty: Pty?
    /// The faces and the cell change with the font size (`TerminalView+Zoom`).
    var fonts: TerminalFonts
    /// The right-to-left runs, shaped once (`TerminalView+Glyphs`).
    var shapedLines = ShapedLines()
    /// The row the cursor was last drawn on (`TerminalView+Redraw`).
    var drawnCursorRow: Int?
    /// The screen and the images of the last drawing, drawn again while a
    /// program holds the drawing (`holdsDrawing`).
    var drawnScreen: (screen: Screen, images: [ImagePlacement])?
    /// A render hold that outlived its second is not obeyed (`renderHold`).
    var holdTimer: Timer?
    var holdExpired = false
    var holdStarted: TimeInterval = 0
    var cell: CGSize
    /// The size of the text now: the config's, until ⌘+, ⌘− or `zoom`.
    var fontSize: Double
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
    /// A finger on a touch screen (`TerminalView+Touch`).
    var touch = TouchState()
    /// The link under the pointer while ⌘ is held (`TerminalView+Links`).
    var links = LinkState()
    /// The labels of Edit › Hints (`TerminalView+Hints`).
    var hints = HintState()
    /// The command the shell runs, from its reports (`TerminalView+ShellIntegration`).
    var commands = CommandWatch()
    /// A command the shell reported ended.
    var onCommandFinished: ((CommandWatch.Finished) -> Void)?
    /// The program's progress and the bell (`TerminalView+Progress`, `+Bell`).
    var status = TabStatus()
    /// The pasteboard and a program's read that waits (`TerminalView+Clipboard`).
    var clipboard = ClipboardState()
    /// A paste that waits for the person (`TerminalView+PasteProtection`).
    var pasteGuard = PasteGuard()
    /// The commands that ended, with their output (`TerminalView+CommandOutput`).
    let commandLog = CommandLog()
    /// The block under the pointer and its menu (`TerminalView+CommandBlocks`).
    var blocks = BlockState()
    /// Save History As…'s panel and its answer (`TerminalView+Export`).
    var history = HistoryState()
    /// A redraw for an image's next animation frame is on its way (`TerminalView+Images`).
    var imageRedrawPending = false
    /// The pointer's shape and its hiding while typing (`TerminalView+PointerShape`).
    var pointerShapes = PointerShapeState()
    /// The program reads a password: no echo, canonical mode (`TerminalView+SecureInput`).
    var passwordPrompt = false
    /// The modes of the pane that a tmux client with this pid shows
    /// (`TmuxPaneModes`): in a tab whose program in front is tmux, a
    /// password prompt is on the pane's tty, not on this pty.
    var tmuxPaneModes: ((pid_t) -> tcflag_t?)?
    /// Which tmux panes the tab's client shows, for a pane's status notice
    /// (`TerminalView+AgentStatus`); nil: the tab's rule decides.
    var paneSights: TmuxPaneSights?
    /// Sees the program's output before the screen takes it: the images
    /// of a tmux tab are kept (`TmuxImageStore`).
    var onOutputData: ((Data) -> Void)?
    /// Images for the alternate screen, held until the program enters it
    /// (`replayImages`).
    var heldImages: Data?
    /// Whether the person turned secure keyboard entry on; the app delegate sets it.
    var secureManual: () -> Bool = { false }
    /// Whether this tab has the keys, or had them last while the app is
    /// behind (`SecureKeyboard.keyed`); the app delegate sets it.
    var hasKeys: () -> Bool = { false }
    /// The output started or ended a password prompt: the owner of secure
    /// input acts now, before the first key of the password, not at its next poll.
    var onPasswordPrompt: (() -> Void)?
    /// An ssh tab's connection, which runs the command again when ssh
    /// loses it (`TerminalView+Reconnect`).
    var reconnect = ReconnectState()
    /// The tab's colour (`TerminalView+TabColor`).
    var tabColor = TabColorState()
    /// The title the app gave the tab (a tmux session's name), shown until
    /// its program sets one.
    var givenTitle: String?
    /// The windows that broadcast input (`TerminalView+Broadcast`); nil
    /// for a tab in none, as in the tests.
    weak var broadcaster: Broadcaster?
    /// Whether the title shows the broadcast's mark now.
    var broadcastShown = false
    /// Where typed bytes go instead of the pty; a test reads them.
    var typedOutput: ((Data) -> Void)?
    /// What the person's own keys do (`TerminalView+KeyBindings`).
    var keyBindings = KeyBindingState()
    /// The scroll indicator at the right edge (`TerminalView+ScrollIndicator`).
    var scrolling = ScrollIndicatorState()
    /// The secret panel's waiting requests (`TerminalView+Secrets`).
    var secrets = SecretPanelState()
    /// Edit › Fill Password; the app delegate sets it.
    var onFillPassword: ((TerminalView) -> Void)?

    /// A terminal with the shell, or with `command` run by the shell
    /// (`-c`), in `directory` (the home folder when nil).
    public init(settings: Settings, environment: [String: String], command: String? = nil, directory: String? = nil) {
        self.settings = settings
        self.environment = environment
        self.command = command
        self.directory = directory
        fontSize = settings.fontSize
        fonts = TerminalFonts(settings, size: CGFloat(settings.fontSize))
        cell = fonts.cell
        terminal = Terminal(columns: 80, rows: 24, settings: settings)
        super.init(frame: .zero)
        terminal.onReply = { [weak self] in self?.pty?.write($0) }
        terminal.runLayouts = { [weak self] in self?.drawnLayouts(row: $0, texts: $1) ?? [] }
        terminal.onTitle = { [weak self] _ in
            self?.updateTabColor()
            self?.showTitle()
        }
        terminal.onNotification = { [weak self] in self?.onNotification?($0, $1) }
        terminal.onBell = { [weak self] in self?.rang() }
        terminal.onRenderHold = { [weak self] held in self?.renderHold(held) }
        connectShell()
        connectProgress()
        connectClipboard()
        connectDrop()
        connectAgentStatus()
        connectTouch()
        connectTabColor()
        connectScrollIndicator()
        // Mouse motion with no button held, for a program that asked for
        // every motion (`mouseMoved`) and a command block's bar, which goes
        // when the pointer leaves (`mouseExited`), and the pointer's shape
        // (`cursorUpdate`). The visible rect follows the frame.
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    // MARK: The program

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followScale()
        updateBlink()
        watchWindow()
        guard window != nil, pty == nil, !reconnect.waits else { return }
        startProgram()
    }

    /// Starts the shell, or the command with it, on a terminal of the
    /// view's size; again when an ssh tab connects again (`TerminalView+Reconnect`).
    func startProgram() {
        let (columns, rows) = grid()
        terminal.resize(columns: columns, rows: rows, cellWidth: pixelCell.width, cellHeight: pixelCell.height)
        let launch = ShellIntegration.launch(command: command, environment: environment)
        do {
            pty = try Pty(
                command: settings.shell, arguments: launch.arguments, environment: environment,
                directory: directory ?? FileManager.default.homeDirectoryForCurrentUser.path, columns: columns, rows: rows,
                width: columns * terminal.cellWidth, height: rows * terminal.cellHeight, login: launch.login,
                onOutput: { [weak self] data in self?.output(data) }, onExit: { [weak self] in self?.programEnded() })
        } catch {
            terminal.write("Elabrava could not start \(settings.shell): \(error)\r\n")
            needsDisplay = true
        }
    }

    /// What the program wrote: the screen, the redraw and what watches the output.
    func output(_ data: Data) {
        onOutputData?(data)
        // A move of the viewport before the output shows the indicator;
        // the output's own does not (`TerminalView+ScrollIndicator`).
        followScroll()
        terminal.write(data)
        followScroll(output: true)
        if let images = heldImages, terminal.isAlternateScreen {
            heldImages = nil
            writeQuietly(images)
        }
        if !holdsDrawing {
            let changed = terminal.changedRows()
            redraw(changed)
            updateBlink()
            noteNewOutput(changed)
        }
        findBar?.terminalChanged()
        hintsOutput()
        // The output may have moved the link under the pointer.
        if links.hovered != nil { hoverLink(at: nil, flags: NSEvent.modifierFlags) }
        blocksMoved()
        // A program may have asked for another pointer (OSC 22).
        updatePointer()
        onChange?()
        if settings.askAgain, denials.feed(data, at: ProcessInfo.processInfo.systemUptime) { onDenial?() }
        if checkPasswordPrompt() { onPasswordPrompt?() }
        checkForeground()
    }

    /// Gives the screen kitty graphics commands that the program sent to
    /// an earlier terminal (`TmuxImageStore`). The terminal keeps images
    /// per screen and tmux draws on the alternate screen, so they wait for
    /// the output that enters it and go in before it is drawn: the images
    /// are there when tmux draws their placeholder cells.
    func replayImages(_ commands: Data) {
        heldImages = commands
    }

    /// Writes to the screen with no answer to the program.
    private func writeQuietly(_ commands: Data) {
        let reply = terminal.onReply
        terminal.onReply = nil
        terminal.write(commands)
        terminal.onReply = reply
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let (columns, rows) = grid()
        terminal.resize(columns: columns, rows: rows, cellWidth: pixelCell.width, cellHeight: pixelCell.height)
        pty?.resize(
            columns: columns, rows: rows, width: columns * terminal.cellWidth, height: rows * terminal.cellHeight)
        placeFindBar()
        placeProgress()
        placeScrollIndicator()
        findBar?.terminalChanged()
        needsDisplay = true
    }

    /// The columns and rows that fit inside the padding.
    private func grid() -> (Int, Int) {
        GridGeometry(cellWidth: Double(cell.width), cellHeight: Double(cell.height)).grid(
            width: Double(bounds.width), height: Double(bounds.height), padding: Double(settings.padding),
            titlebar: Double(titlebarHeight))
    }

    /// The window's content goes under its transparent title bar; the text starts below it.
    var titlebarHeight: CGFloat {
        guard let window else { return 0 }
        return window.titlebarHeight
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        tickImages()
        // A blink, an expose or a resize during a synchronized update draws
        // the last whole frame, not half of the new one.
        let (screen, images) =
            holdsDrawing ? drawnScreen ?? (terminal.screen(), terminal.images()) : (terminal.screen(), terminal.images())
        drawnScreen = (screen, images)
        drawnCursorRow = screen.cursorPlace?.row
        // Only the default background is translucent (`[window] opacity`);
        // the selection and the cursor cover it (`coverBackground`).
        NSColor(screen.background).withAlphaComponent(CGFloat(settings.opacity)).setFill()
        dirtyRect.fill()
        let origin = gridOrigin
        let found = findBar?.search.highlights() ?? []
        let grid = gridRect(columns: screen.rows.first?.count ?? 0, rows: screen.rows.count)
        drawImages(images, layer: .belowBackground, clip: grid)

        for (y, row) in screen.rows.enumerated() where drawsRow(y) {
            let top = origin.y + CGFloat(y) * cell.height
            for (x, item) in row.enumerated() {
                guard let background = item.colors(on: screen.background).background else { continue }
                NSColor(background).setFill()
                CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height).fill()
            }
            drawImages(images, layer: .belowText, clip: CGRect(x: grid.minX, y: top, width: grid.width, height: cell.height))
            let runs = Bidi.runs(row.map(\.text))
            // Each right-to-left run's line, shaped once (cached), gives
            // where its cells show to the selection, the highlights and the icons.
            let lines = runs.filter(\.rightToLeft).map { (run: $0, shaped: shapedLine(row, run: $0, on: screen.background)) }
            let layouts = lines.map { Bidi.Layout(run: $0.run, edges: $0.shaped.edges) }
            let cursor = screen.cursorPlace.flatMap { $0.row == y ? origin.x + CGFloat($0.column) * cell.width : nil }
            var glyphs = GlyphRow(shaper: fonts.shaper, cellWidth: cell.width, cursor: cursor)
            if y < screen.selected.count, let columns = screen.selected[y] {
                for part in Bidi.visualSpans(columns, in: runs, layouts: layouts) {
                    fillSelection(part, top: top, left: origin.x, on: screen.background)
                }
            }
            if y < found.count { fillMatches(found[y], runs: runs, layouts: layouts, top: top, left: origin.x) }
            fillHints(y: y, runs: runs, top: top, left: origin.x)
            for line in lines {
                draw(line.shaped, run: line.run, top: top, left: origin.x)
                // An icon keeps a space in the line and is drawn after it,
                // on its own, fitted to its cells.
                for x in line.run.columns where fonts.drawsSymbol(row[x].text) {
                    let item = row[x]
                    let start = Bidi.visualStart(x, width: item.wide ? 2 : 1, in: runs, layouts: layouts)
                    let place = CGRect(
                        x: origin.x + CGFloat(start) * cell.width, y: top, width: cell.width, height: cell.height)
                    drawGlyph(item, in: place, color: glyphColor(item, on: screen.background))
                }
            }
            for run in runs where !run.rightToLeft {
                for x in run.columns where !row[x].text.isEmpty && !row[x].isImagePlaceholder {
                    let item = row[x]
                    let place = CGRect(x: origin.x + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height)
                    let color = glyphColor(item, on: screen.background)
                    if drawBox(item, in: place, color: color) { continue }
                    if glyphs.add(item, x: place.minX, fonts: fonts, color: color) { continue }
                    drawGlyph(item, in: place, color: color)
                }
            }
            if let context = NSGraphicsContext.current?.cgContext { glyphs.draw(top: top + fonts.inset, in: context) }
            drawLines(row, top: top, left: origin.x, on: screen.background)
            drawLinkUnderline(row, y: y, runs: runs, top: top, left: origin.x, on: screen.background)
        }
        drawPromptMarks(origin: origin)
        drawBlockBar(origin: origin)
        drawImages(images, layer: .aboveText, clip: grid)
        drawHintLabels(screen, origin: origin)

        // Inside a right-to-left run the cursor shows on its cell's letter,
        // where the line put it: the cursor and the composed text both go there.
        drawCursor(screen, origin: origin)
        if let shown = cursorSpan(screen) { drawMarkedText(at: origin, span: shown.span, row: shown.row) }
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
    /// a right-to-left run, or an icon inside one, at the column it shows at.
    /// An icon of the symbols font, which the cascade shrinks to one cell,
    /// is centred in its cells (`Typeface.symbolPlace`).
    func drawGlyph(_ item: ElabravaCore.Cell, in place: CGRect, color: NSColor) {
        let text = NSAttributedString(string: item.text, attributes: attributes(item, color: color))
        guard fonts.drawsSymbol(item.text), let context = NSGraphicsContext.current?.cgContext else {
            text.draw(at: CGPoint(x: place.minX, y: place.minY + fonts.inset))
            return
        }
        // `draw(at:)` puts the baseline one ascent below the point; the
        // cell's baseline is `inset` lower (`font.line_height`).
        let ascent = fonts.regular.ascender
        let baseline = fonts.inset + ascent
        let icon = Typeface.symbolPlace(
            width: Double(text.size().width), columns: item.wide ? 2 : 1, cellWidth: Double(cell.width),
            cellHeight: Double(cell.height), baseline: Double(baseline), em: fonts.symbolEm)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: place.minX + CGFloat(icon.offset), y: place.minY + baseline - CGFloat(icon.lift))
        text.draw(at: CGPoint(x: 0, y: -ascent))
    }

    public override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        if window?.isKeyWindow == true { reportFocus(true) }
        return true
    }

    public override func resignFirstResponder() -> Bool {
        leaveHints()
        needsDisplay = true
        if window?.isKeyWindow == true { reportFocus(false) }
        return true
    }

    // MARK: Input

    @objc public func paste(_ sender: Any?) {
        guard let text = pastedText(from: clipboard.pasteboard) else { return }
        pasteChecked(text)
    }

    /// Text as typed: the program reads it as its input, and the viewport
    /// goes back to the bottom, where the program writes.
    func send(_ text: String) {
        send(Data(text.utf8))
    }

    /// A paste or a drop of `text`, as the program asked for it
    /// (`Terminal.pasteData`), once `pasteChecked` let it go.
    func sendPaste(_ text: String) {
        let data = terminal.pasteData(text)
        if let output = pasteGuard.output { output(data) } else { send(data) }
    }

    /// Bytes as typed (`send(_:)` of a text).
    func send(_ input: Data) {
        guard !input.isEmpty else { return }
        if !terminal.isAtBottom {
            terminal.scrollToBottom()
            needsDisplay = true
        }
        if let typedOutput { typedOutput(input) } else { pty?.write(input) }
        inputSent(input)
    }

    // MARK: For the control socket

    /// The bottom of the screen, also while the person reads the history.
    var screen: Screen { terminal.activeScreen() }
    var title: String { terminal.title }
    /// The title before the marks: the program's, else the one the app gave.
    var baseTitle: String { terminal.title.isEmpty ? givenTitle ?? reconnect.watch?.host ?? "" : terminal.title }
    var columns: Int { terminal.columns }
    var rows: Int { terminal.rowCount }
    var pid: Int32? { pty?.pid }

    /// Hangs up on the program, as when the window closes.
    func hangUp() {
        endAsks()
        cancelSecrets()
        reconnect.stop()
        pty?.terminate()
        leaveWindow()
    }

    /// The waits for the window to become key (the bell's mark, the done
    /// and error records) and the autoscroll belong to one window: they
    /// stop when the view leaves it or the tab closes, which leaves the
    /// view in its window.
    func leaveWindow() {
        for observer in [status.shownObserver, status.agentShownObserver].compactMap(\.self) {
            NotificationCenter.default.removeObserver(observer)
        }
        status.shownObserver = nil
        status.agentShownObserver = nil
        stopAutoscroll()
    }

    /// In a new window the waits start again.
    private func watchWindow() {
        if status.bell.marked { waitToBeShown() }
        waitForAgentShown()
    }
}

extension NSWindow {
    /// The height of the title bar (and the tab bar) over the content,
    /// which goes under them (`.fullSizeContentView`).
    var titlebarHeight: CGFloat { frame.height - contentLayoutRect.height }
}
