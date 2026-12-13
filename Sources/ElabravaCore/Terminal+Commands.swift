import Foundation
import GhosttyVt

/// The commands a tab's shell ran, the last `limit` of them, from its
/// OSC 133 reports (`Terminal.PromptEvent`). Each keeps three cells that
/// libghostty-vt tracks (`grid_ref_tracked.h`) as the rows scroll, leave
/// the history or rewrap: the row its command is typed on (B, else A), where its output
/// starts (C) and where it ends (D); the prompt shown now also keeps where
/// its input starts (B), for Run Again. So its output is read from the
/// terminal when asked, not copied as it comes. Use it from the terminal's
/// thread.
public final class CommandLog {
    /// How many finished commands a tab keeps.
    public static let limit = 100

    /// One command, from its prompt to its end.
    private final class Entry {
        /// Its block's id (`CommandBlock.id`).
        let id: Int
        var prompt: GhosttyTrackedGridRef?
        /// The cursor where the input starts (B), while it is the prompt shown now.
        var input: GhosttyTrackedGridRef?
        var outputStart: GhosttyTrackedGridRef?
        var outputEnd: GhosttyTrackedGridRef?
        /// The cursor waited to wrap at the end: the last cell is its own.
        var endWrapped = false
        /// Nil until the command starts (C).
        var command: String?
        var folder: String?
        var started = 0.0
        var exitCode: Int32?
        var seconds = 0.0

        init(id: Int) { self.id = id }

        /// The tab may free its terminal first: the library detaches a
        /// terminal's tracked cells when it frees it, and allows their free
        /// after (`grid_ref_tracked.h`).
        deinit {
            ghostty_tracked_grid_ref_free(prompt)
            ghostty_tracked_grid_ref_free(input)
            ghostty_tracked_grid_ref_free(outputStart)
            ghostty_tracked_grid_ref_free(outputEnd)
        }
    }

    private let limit: Int
    /// The prompt shown now, or the command that runs.
    private var current: Entry?
    /// The finished commands, the oldest first.
    private var finished: [Entry] = []
    /// The id of the last entry made.
    private var lastID = 0

    public init(limit: Int = CommandLog.limit) {
        self.limit = max(limit, 1)
    }

    /// How many finished commands it keeps.
    public var count: Int { finished.count }

    /// The command that runs now and for how long at `time`; nil at a prompt.
    public func running(at time: Double) -> (command: String, seconds: Double)? {
        guard let current, let command = current.command else { return nil }
        return (command, max(time - current.started, 0))
    }

    /// One step the shell reported in `terminal`, at `time` in seconds on a
    /// clock that only goes forward (`systemUptime`). The cursor is where
    /// the step happened, since the library calls back after it updated the
    /// screen. Steps on the alternate screen are not commands of the shell.
    public func record(_ step: Terminal.PromptEvent, in terminal: Terminal, at time: Double) {
        guard !terminal.isAlternateScreen else { return }
        switch step {
        case .promptStart:
            // A prompt drawn again (a resize, an empty line) moves the
            // mark. A command that never reported its end ends here.
            if let current, current.command != nil { finish(current, exitCode: nil, in: terminal, at: time) }
            let entry = current ?? newEntry()
            terminal.trackCursor(&entry.prompt, rowStart: true)
            ghostty_tracked_grid_ref_free(entry.input)
            entry.input = nil
            current = entry
        case .inputStart:
            // The prompt's row is the one the command is typed on: the last
            // of a prompt of many lines.
            let entry = current ?? newEntry()
            guard entry.command == nil else { return }
            terminal.trackCursor(&entry.prompt, rowStart: true)
            terminal.trackCursor(&entry.input, rowStart: false)
            current = entry
        case .commandStart(let command):
            if let current, let running = current.command {
                // A second integration (a prompt theme's own marks) sends a
                // C of its own, often with no command line: it is the same
                // command, and the one with a command line names it.
                if running.isEmpty || command.isEmpty {
                    if running.isEmpty { current.command = command }
                    return
                }
                finish(current, exitCode: nil, in: terminal, at: time)
            }
            let entry = current ?? newEntry()
            entry.command = command
            entry.folder = terminal.shellFolder?.shown
            entry.started = time
            terminal.trackCursor(&entry.outputStart, rowStart: false)
            current = entry
        case .commandEnd(let exitCode):
            // A D with no C (an empty line) ends nothing.
            guard let current, current.command != nil else { return }
            finish(current, exitCode: exitCode, in: terminal, at: time)
        }
    }

    private func newEntry() -> Entry {
        lastID += 1
        return Entry(id: lastID)
    }

    private func finish(_ entry: Entry, exitCode: Int32?, in terminal: Terminal, at time: Double) {
        entry.exitCode = exitCode
        entry.seconds = max(time - entry.started, 0)
        terminal.trackCursor(&entry.outputEnd, rowStart: false)
        entry.endWrapped = terminal.cursorWaitsToWrap
        ghostty_tracked_grid_ref_free(entry.input)
        entry.input = nil
        finished.append(entry)
        if finished.count > limit { finished.removeFirst(finished.count - limit) }
        current = nil
    }

    /// The finished command `index` back: 0 is the last one, 1 the one
    /// before. Nil when there is none. Its `output` is nil on the alternate
    /// screen too: the output is on the primary screen, and the library
    /// reads text only from the screen that shows.
    public func command(_ index: Int, in terminal: Terminal) -> CommandOutput? {
        guard index >= 0, index < finished.count else { return nil }
        let entry = finished[finished.count - 1 - index]
        let (output, complete) = terminal.isAlternateScreen ? (nil, false) : read(entry, in: terminal)
        return CommandOutput(
            command: entry.command ?? "", output: output, complete: complete, exitCode: entry.exitCode,
            seconds: entry.seconds, folder: entry.folder)
    }

    /// Every finished command, the last first; `output` is not read.
    public var commands: [CommandOutput] {
        finished.reversed().map {
            CommandOutput(
                command: $0.command ?? "", output: nil, exitCode: $0.exitCode, seconds: $0.seconds, folder: $0.folder)
        }
    }

    /// The control socket's `output` of the command `index` back in the
    /// tab `tab`: `noSuchCommand` when it kept none so far back, and
    /// `alternateScreen` while a full-screen program hides the output.
    public func output(_ index: Int, tab: Int, in terminal: Terminal) -> Result<CommandOutput, Control.Failure> {
        guard let command = command(index, in: terminal) else {
            return .failure(
                Control.Failure(
                    .noSuchCommand, "Tab \(tab) keeps \(count) finished commands; index \(index) is not one of them."))
        }
        guard !terminal.isAlternateScreen else {
            return .failure(
                Control.Failure(
                    .alternateScreen,
                    "Tab \(tab) shows the alternate screen of a full-screen program (such as less or vim); the output can be read when it ends."
                ))
        }
        return .success(command)
    }

    /// The cells of the output of the command `index` back, in the whole
    /// screen; nil when it printed nothing, its rows left the history, or
    /// the alternate screen shows.
    public func outputCells(_ index: Int, in terminal: Terminal) -> SelectionRange? {
        guard index >= 0, index < finished.count, !terminal.isAlternateScreen else { return nil }
        return cells(of: finished[finished.count - 1 - index], in: terminal).range
    }

    /// A mark for each prompt row in the viewport: the finished commands'
    /// and the current one's. None on the alternate screen, whose rows are
    /// not the shell's.
    public func marks(in terminal: Terminal) -> [PromptMark] {
        guard !terminal.isAlternateScreen, let top = terminal.viewportTop else { return [] }
        let place = { (ref: GhosttyTrackedGridRef?) in ref.flatMap(terminal.screenPoint(tracked:)) }
        let entries = finished + (current.map { [$0] } ?? [])
        var marks: [PromptMark] = []
        for (index, entry) in entries.enumerated() {
            guard let prompt = place(entry.prompt) else { continue }
            // With no history, the library moves the cells of rows that
            // scroll away to the top left (see `cells(of:)`): a prompt
            // that is not before its own output start and the next prompt
            // left the screen.
            if let start = place(entry.outputStart), start <= prompt { continue }
            if index + 1 < entries.count, let next = place(entries[index + 1].prompt), next <= prompt { continue }
            let shown = prompt.row - top
            guard (0..<terminal.rowCount).contains(shown) else { continue }
            let state: PromptMark.State =
                entry === current ? .current : (entry.exitCode ?? 0) != 0 ? .failed : .succeeded
            marks.removeAll { $0.row == shown }
            marks.append(PromptMark(row: shown, state: state))
        }
        return marks
    }

    /// The finished commands as blocks of rows in the whole screen, the
    /// oldest first: each from its prompt row to the last row of its
    /// output (`CommandBlock.rows`). None on the alternate screen, whose
    /// rows are not the shell's.
    public func blocks(in terminal: Terminal) -> [CommandBlock] {
        guard !terminal.isAlternateScreen else { return [] }
        let place = { (ref: GhosttyTrackedGridRef?) in ref.flatMap(terminal.screenPoint(tracked:)) }
        let entries = finished + (current.map { [$0] } ?? [])
        return finished.indices.compactMap { index in
            let entry = entries[index]
            let next = index + 1 < entries.count ? place(entries[index + 1].prompt) : nil
            guard
                let rows = CommandBlock.rows(
                    prompt: place(entry.prompt), outputStart: place(entry.outputStart), outputEnd: place(entry.outputEnd),
                    endWrapped: entry.endWrapped, nextPrompt: next)
            else { return nil }
            return CommandBlock(id: entry.id, rows: rows, exitCode: entry.exitCode)
        }
    }

    /// The block at row `row` of the viewport, from 0 at its top; nil
    /// outside the viewport, on the alternate screen, or where no block is.
    public func block(atViewportRow row: Int, in terminal: Terminal) -> CommandBlock? {
        guard (0..<terminal.rowCount).contains(row), let top = terminal.viewportTop else { return nil }
        return CommandBlock.at(row: top + row, in: blocks(in: terminal))
    }

    /// The block `id` and its rows in the viewport, while some of them show.
    public func shownBlock(_ id: Int, in terminal: Terminal) -> (block: CommandBlock, rows: ClosedRange<Int>)? {
        guard let top = terminal.viewportTop, let block = blocks(in: terminal).last(where: { $0.id == id }),
            let rows = block.shown(top: top, count: terminal.rowCount)
        else { return nil }
        return (block, rows)
    }

    /// The index (0: the last finished command) of the block `id`; nil when
    /// the log no longer keeps it.
    public func index(of id: Int) -> Int? {
        finished.lastIndex { $0.id == id }.map { finished.count - 1 - $0 }
    }

    /// Whether the shell waits at its prompt with nothing typed
    /// (`CommandBlock.atPrompt`).
    public func atPrompt(in terminal: Terminal) -> Bool {
        let input = current?.input.flatMap(terminal.screenPoint(tracked:))
        return CommandBlock.atPrompt(
            running: current?.command != nil, alternateScreen: terminal.isAlternateScreen, inputStart: input,
            cursor: terminal.cursorPoint)
    }

    /// Where the input of the prompt that waits now starts (B); nil while a
    /// command runs, before the shell sent a B, and on the alternate screen.
    public func waitingInput(in terminal: Terminal) -> GridPoint? {
        guard let current, current.command == nil, !terminal.isAlternateScreen else { return nil }
        return current.input.flatMap(terminal.screenPoint(tracked:))
    }

    /// The cells between an entry's C and D, as they are now: `complete`
    /// is false when the history dropped the first rows, and the cells then
    /// start at the oldest row; `kept` is false when it dropped them all.
    private func cells(of entry: Entry, in terminal: Terminal) -> (range: SelectionRange?, complete: Bool, kept: Bool) {
        let place = { (ref: GhosttyTrackedGridRef?) in ref.flatMap(terminal.screenPoint(tracked:)) }
        let prompt = place(entry.prompt)
        // A full history drops a row's tracked cells; with no history at
        // all, the library moves the cells of a row that scrolls away to
        // the top left instead. So a cell that is no longer after the
        // prompt above it left too.
        let after = { (point: GridPoint?) in point.flatMap { point in prompt.map { point > $0 } ?? true } ?? false }
        let start = place(entry.outputStart)
        guard let end = place(entry.outputEnd), after(end) else { return (nil, false, false) }
        let whole = after(start)
        let range = CommandOutput.cells(
            from: whole ? start ?? end : GridPoint(column: 0, row: 0), to: end, endWrapped: entry.endWrapped,
            columns: terminal.columns)
        return (range, whole, true)
    }

    /// The text of an entry's output and whether it is whole.
    private func read(_ entry: Entry, in terminal: Terminal) -> (String?, Bool) {
        let cells = cells(of: entry, in: terminal)
        guard cells.kept else { return (nil, false) }
        guard let range = cells.range else { return ("", cells.complete) }
        return (terminal.text(range), cells.complete)
    }
}

extension Terminal {
    /// Selects the output of the command `index` back in `log`, and scrolls
    /// the viewport to its first row when that row is not in view. False
    /// when it has no output on the screen or in the history.
    @discardableResult
    public func selectOutput(_ index: Int, in log: CommandLog) -> Bool {
        guard let range = log.outputCells(index, in: self) else { return false }
        select(range)
        if let top = viewportTop, !(top..<top + rowCount).contains(range.start.row) {
            var behavior = GhosttyTerminalScrollViewport()
            behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
            behavior.value.row = max(range.start.row, 0)
            ghostty_terminal_scroll_viewport(terminal, behavior)
        }
        return true
    }

    /// Select All (⌘A): the last command's output, or everything when that
    /// output is selected already, the command printed nothing or left no
    /// rows, or the alternate screen shows (a full-screen program, such as
    /// a tmux client, whose screen is all the terminal keeps there).
    public func selectAll(in log: CommandLog) {
        if let output = log.outputCells(0, in: self), selectionRange != output, selectOutput(0, in: log) { return }
        selectAll()
    }

    /// Points `tracked` at the cursor, or at the first cell of its row.
    fileprivate func trackCursor(_ tracked: inout GhosttyTrackedGridRef?, rowStart: Bool) {
        guard let cursor = cursorPoint else { return }
        track(&tracked, rowStart ? GridPoint(column: 0, row: cursor.row) : cursor)
    }

    /// The cursor's cell in the whole screen.
    var cursorPoint: GridPoint? {
        var x: UInt16 = 0
        var y: UInt16 = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x)
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return ref(GHOSTTY_POINT_TAG_ACTIVE, column: Int(x), row: Int(y)).flatMap(screenPoint)
    }

    /// Whether the cursor sits on the last column waiting to wrap.
    fileprivate var cursorWaitsToWrap: Bool {
        var wraps = false
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_PENDING_WRAP, &wraps)
        return wraps
    }

    /// The text from one cell of the whole screen to another, both
    /// included, as Copy gives it: rows that only wrapped are joined,
    /// spaces at the ends of lines dropped, right-to-left text in logical
    /// order.
    func text(_ range: SelectionRange) -> String? {
        let (first, last) = range.ordered
        guard let start = ref(GHOSTTY_POINT_TAG_SCREEN, column: first.column, row: first.row),
            let end = ref(GHOSTTY_POINT_TAG_SCREEN, column: last.column, row: last.row)
        else { return nil }
        var selection = GhosttySelection()
        selection.start = start
        selection.end = end
        return formattedText(selection)
    }
}
