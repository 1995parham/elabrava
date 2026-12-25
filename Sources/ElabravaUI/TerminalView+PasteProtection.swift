import AppKit
import ElabravaCore

/// What the view keeps for paste protection.
struct PasteGuard {
    /// Asks the person whether to paste, then calls back with the answer;
    /// nil shows a sheet on the window. A test records.
    var ask: ((PasteProtection.Question, @escaping (Bool) -> Void) -> Void)?
    /// A question is on screen: another paste is dropped, with no second sheet.
    var asking = false
    /// Where a paste's bytes go instead of the pty; a test reads them.
    var output: ((Data) -> Void)?
    /// Finds the tmux pane behind the tab, then calls back on the main
    /// queue; nil asks the tab's tmux client's server. A test answers.
    var tmuxPane: ((@escaping @MainActor (PasteProtection.TmuxPane) -> Void) -> Void)?
}

/// ⌘V, Edit › Paste and a drop go through `pasteChecked`: a paste that
/// could run or change commands (`PasteProtection`, core) waits for the
/// person on a sheet, with Cancel the default. The control socket's `send`
/// and `keys` are typing, not pastes, and are never asked about.
extension TerminalView {
    /// Pastes `text`, after asking when `[clipboard] paste_protection`
    /// finds it unsafe for the program that reads it.
    func pasteChecked(_ text: String) {
        // In a broadcast every tab gets the paste (`TerminalView+Broadcast`).
        let receivers = broadcastReceivers()
        guard receivers.isEmpty else { return broadcastPaste(text, receivers: receivers.count) }
        guard settings.clipboard.pasteProtection else { return sendPaste(text) }
        guard !pasteGuard.asking else { return }
        let bracketed = terminal.bracketedPaste
        // Only a tmux client in front can make a bracketed paste go to a
        // pane without the frame, so only then is its server asked.
        guard bracketed, PasteProtection.check(text, bracketed: false) != .safe else {
            return decidePaste(text, bracketed: bracketed)
        }
        // A paste while tmux is asked is dropped, as one while the sheet is up.
        pasteGuard.asking = true
        let answered: @MainActor (PasteProtection.TmuxPane) -> Void = { [weak self] pane in
            guard let self else { return }
            pasteGuard.asking = false
            decidePaste(text, bracketed: PasteProtection.bracketed(terminal: true, tmuxPane: pane))
        }
        if let tmuxPane = pasteGuard.tmuxPane { tmuxPane(answered) } else { askTmux(answered) }
    }

    private func decidePaste(_ text: String, bracketed: Bool) {
        guard case .ask(let reasons) = PasteProtection.check(text, bracketed: bracketed) else { return sendPaste(text) }
        askToPaste(PasteProtection.question(for: text, reasons: reasons)) { [weak self] in self?.sendPaste(text) }
    }

    /// Shows `question` and calls `paste` when the person pastes; one
    /// question at a time.
    func askToPaste(_ question: PasteProtection.Question, button: String = "Paste", then paste: @escaping () -> Void) {
        let answer = { [weak self] (allowed: Bool) in
            guard let self else { return }
            pasteGuard.asking = false
            if allowed { paste() }
        }
        if let ask = pasteGuard.ask {
            pasteGuard.asking = true
            return ask(question, answer)
        }
        guard let window else { return }
        pasteGuard.asking = true
        Self.pasteAlert(question, button: button).beginSheetModal(for: window) { answer($0 == .alertSecondButtonReturn) }
    }

    /// The sheet: the title, why, and the text's first lines, with Cancel
    /// first, so Return cancels (and Escape, through `PastePreview`), and
    /// Paste (or `button`: Run Again asks here too) marked as a risky action.
    static func pasteAlert(_ question: PasteProtection.Question, button: String = "Paste") -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = question.title
        alert.informativeText = question.message
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        let paste = alert.addButton(withTitle: button)
        paste.keyEquivalent = ""
        paste.hasDestructiveAction = true
        alert.accessoryView = PastePreview(question.preview, cancel: cancel)
        return alert
    }

    /// Asks the server of the tmux client in the terminal's foreground
    /// group, if there is one, about its active pane. Finding the client
    /// takes a few system calls, so with no tmux the answer comes at once
    /// and the paste keeps its place among the keys; only the tmux command
    /// runs away from the main thread.
    private func askTmux(_ done: @escaping @MainActor (PasteProtection.TmuxPane) -> Void) {
        guard let group = pty?.foregroundGroup, let tty = pty?.terminalName,
            let client = TmuxClient.find(among: ProcessGroup.members(group))
        else { return done(.none) }
        DispatchQueue.global(qos: .userInitiated).async {
            let pane: PasteProtection.TmuxPane = client.paneBracketed(client: tty).map { .known($0) } ?? .unknown
            DispatchQueue.main.async { MainActor.assumeIsolated { done(pane) } }
        }
    }
}

/// The text's first lines under the sheet's message. A button holds one
/// key equivalent, and Return is Cancel's, so Escape is caught here: the
/// window offers every key it does not handle to its views.
final class PastePreview: NSView {
    let label: NSTextField
    private weak var cancel: NSButton?

    init(_ text: String, cancel: NSButton) {
        label = NSTextField(wrappingLabelWithString: text)
        self.cancel = cancel
        label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byCharWrapping
        label.preferredMaxLayoutWidth = 360
        label.frame.size = label.fittingSize
        super.init(frame: label.frame)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.function)
        guard event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1b}", modifiers.isEmpty, let cancel else {
            return super.performKeyEquivalent(with: event)
        }
        cancel.performClick(nil)
        return true
    }
}
