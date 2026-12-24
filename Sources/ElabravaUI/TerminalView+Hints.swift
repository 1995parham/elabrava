import AppKit
import ElabravaCore

/// What the view keeps of hints.
struct HintState {
    /// The hints on the screen and the keys typed; nil when none show.
    var session: Hints.Session?
}

/// Edit › Hints: a label over each match of the screen (`Hints`, core).
/// While they show, every key goes to them and none to the program: a
/// label copies its match, the label with Shift opens or pastes it, and
/// any other key leaves. Output that changes a labelled match, a scroll, a
/// click or the keys going elsewhere leave too.
extension TerminalView {
    @objc func showHints(_ sender: Any?) {
        let found = terminal.hints(settings.hints)
        hints.session = found.isEmpty ? nil : Hints.Session(hints: found)
        needsDisplay = true
    }

    /// Hints leave, and the labels go.
    func leaveHints() {
        guard hints.session != nil else { return }
        hints.session = nil
        needsDisplay = true
    }

    /// A key while hints show; false when none show, and the key goes on.
    func hintKey(_ event: NSEvent) -> Bool {
        guard var session = hints.session else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let letter = flags.isEmpty ? Hints.letter(keyCode: event.keyCode) : nil
        let step = session.type(letter, shift: event.modifierFlags.contains(.shift))
        hints.session = session
        switch step {
        case .more:
            needsDisplay = true
        case .leave:
            leaveHints()
        case .pick(let hint, let open):
            leaveHints()
            pick(hint, open: open)
        }
        return true
    }

    /// Output reached the screen: hints stay while every labelled match
    /// is still there, with the same text in the same cells.
    func hintsOutput() {
        guard let session = hints.session else { return }
        let now = terminal.hints(settings.hints)
        let kept = session.hints.allSatisfy { hint in
            now.contains { $0.text == hint.text && $0.url == hint.url && $0.spans == hint.spans }
        }
        if !kept { leaveHints() }
    }

    /// Does what a pick asks for (`Hints.action`).
    func pick(_ hint: Hint, open: Bool) {
        let local = filesAreLocal
        let action = Hints.action(
            for: hint, open: open, editor: settings.editor, folder: local ? terminal.folder : nil,
            exists: { local && FileManager.default.fileExists(atPath: $0) })
        switch action {
        case .copy(let text): put(text)
        case .paste(let text): sendPaste(text)
        case .open(let target): links.opener.open(target)
        case .edit(let arguments, let folder): openEditor(arguments, folder: folder)
        }
    }

    /// Whether the paths on the screen are this Mac's: not while the
    /// shell reports a folder of another host, in an ssh tab of `[tmux]`,
    /// or while an ssh command runs.
    var filesAreLocal: Bool {
        terminal.shellFolder?.host == nil && tabColor.host == nil
            && commands.command.flatMap(SSHHosts.destination(ofCommand:)) == nil
    }

    /// The editor on a file: a new window of the session in a tmux tab,
    /// made by the client's own server off the main thread, else a new tab
    /// beside this one (`blocks.openAgent`, as Ask Agent opens one).
    func openEditor(_ arguments: [String], folder: String) {
        if let group = pty?.foregroundGroup, let tty = pty?.terminalName,
            let client = TmuxClient.find(among: ProcessGroup.members(group))
        {
            let environment = ProcessInfo.processInfo.environment
            TmuxTabs.ask {
                TmuxEditor.open(arguments, folder: folder, client: client, tty: tty, environment: environment)
            } then: { opened in
                if !opened { NSSound.beep() }
            }
            return
        }
        blocks.openAgent?(EditorCommand.launch(arguments, folder: folder))
    }

    // MARK: Drawing

    /// The matches of the hints that show on one row, under the text, in
    /// the find bar's colour; mirrored inside a right-to-left run.
    func fillHints(y: Int, runs: [Bidi.Run], top: CGFloat, left: CGFloat) {
        guard let session = hints.session else { return }
        NSColor(settings.searchMatch.color).withAlphaComponent(CGFloat(settings.searchMatch.alpha) / 255).setFill()
        for hint in session.shown {
            for span in hint.spans where span.row == y {
                for part in Bidi.visualColumns(span.columns, in: runs) {
                    CGRect(
                        x: left + CGFloat(part.lowerBound) * cell.width, y: top, width: CGFloat(part.count) * cell.width,
                        height: cell.height
                    ).fill(using: .sourceOver)
                }
            }
        }
    }

    /// The labels, over the text: each at the leftmost cell where its
    /// match's first row shows, in the cursor's colour with the
    /// background's letters, without the keys already typed.
    func drawHintLabels(_ screen: Screen, origin: CGPoint) {
        guard let session = hints.session else { return }
        let columns = screen.rows.first?.count ?? 0
        var runs: [Int: [Bidi.Run]] = [:]
        let font = fonts.font(bold: true, italic: false)
        for hint in session.shown {
            guard let span = hint.spans.first, screen.rows.indices.contains(span.row) else { continue }
            let rowRuns = runs[span.row] ?? Bidi.runs(screen.rows[span.row].map(\.text))
            runs[span.row] = rowRuns
            let start = Bidi.visualColumns(span.columns, in: rowRuns).map(\.lowerBound).min() ?? span.columns.lowerBound
            let label = String(hint.label.dropFirst(session.typed.count))
            let x = max(0, min(start, columns - label.count))
            let place = CGRect(
                x: origin.x + CGFloat(x) * cell.width, y: origin.y + CGFloat(span.row) * cell.height,
                width: CGFloat(label.count) * cell.width, height: cell.height)
            NSColor(settings.cursor).setFill()
            place.fill()
            for (index, letter) in label.enumerated() {
                NSAttributedString(
                    string: String(letter), attributes: [.font: font, .foregroundColor: NSColor(screen.background)]
                ).draw(at: CGPoint(x: place.minX + CGFloat(index) * cell.width, y: place.minY + fonts.inset))
            }
        }
    }
}
