import AppKit
import ElabravaCore

/// What the view keeps for the clipboard.
struct ClipboardState {
    /// The pasteboard of ⌘C, ⌘V and the program's requests; a test gives its own.
    var pasteboard = NSPasteboard.general
    /// Asks the person whether a program may read the clipboard, then calls
    /// back with the answer; nil shows a sheet on the window. A test records.
    var ask: ((Clipboard.ReadRequest, @escaping (Bool) -> Void) -> Void)?
    /// A question is on screen: another read gets the empty answer at once.
    var asking = false
    /// Where the answer of a read goes instead of the pty; a test reads it.
    var output: ((Data) -> Void)?
    /// Takes the notice away.
    var noticeTimer: Timer?
    /// Makes the RTF of the last Copy with Colours when an app pastes it
    /// (`TerminalView+Export`); kept here, so it lives while it is on the pasteboard.
    var rtfPromise: RTFPromise?
}

/// The clipboard: ⌘C and copy on select put the selection on the
/// pasteboard, a program writes it with OSC 52 and reads it as
/// `[clipboard] read` allows (`Terminal+Clipboard`, core), and a short
/// notice says what was copied when `[clipboard] notice` is on.
extension TerminalView {
    /// From `init`: the terminal's clipboard requests.
    func connectClipboard() {
        terminal.onCopy = { [weak self] text in self?.programCopied(text) }
        terminal.readPasteboard = { [weak self] in self?.clipboard.pasteboard.string(forType: .string) }
        terminal.onClipboardRead = { [weak self] request in self?.askToRead(request) }
    }

    /// Puts `text` on the pasteboard, and shows the notice.
    func put(_ text: String) {
        clipboard.pasteboard.clearContents()
        clipboard.pasteboard.setString(text, forType: .string)
        if settings.clipboard.notice { showNotice(Clipboard.notice(for: text)) }
    }

    /// The mouse button went up on a selection: copied at once with
    /// `[clipboard] copy_on_select`.
    func selectionFinished() {
        guard settings.clipboard.copyOnSelect, let text = terminal.selectedText, !text.isEmpty else { return }
        put(text)
    }

    private func programCopied(_ text: String?) {
        if let text {
            put(text)
        } else {
            clipboard.pasteboard.clearContents()
        }
    }

    /// A program asks to read the clipboard and `[clipboard] read` is
    /// "ask": a sheet on this tab's window names the request, and the
    /// program gets the text only after the person allows it. The sheet
    /// does not hold the app or the other tabs; one question at a time.
    private func askToRead(_ request: Clipboard.ReadRequest) {
        let reply = { [weak self] (allowed: Bool) in
            guard let self else { return }
            let text = allowed ? Clipboard.readable(clipboard.pasteboard.string(forType: .string)) : nil
            let data = request.answer(text)
            if let output = clipboard.output { output(data) } else { pty?.write(data) }
        }
        // Only the answer to the question on screen ends it; a read refused
        // while it is up leaves the question up.
        let answer = { [weak self] (allowed: Bool) in
            self?.clipboard.asking = false
            reply(allowed)
        }
        guard !clipboard.asking else { return reply(false) }
        if let ask = clipboard.ask {
            clipboard.asking = true
            return ask(request, answer)
        }
        guard let window else { return reply(false) }
        clipboard.asking = true
        let alert = NSAlert()
        alert.messageText = "A program asks to read the clipboard"
        let copied = clipboard.pasteboard.string(forType: .string)?.count ?? 0
        let tab = title.isEmpty ? "this tab" : "“\(title)”"
        alert.informativeText =
            "The program in \(tab) wants the text you copied (\(copied) characters). It can send it anywhere, "
            + "also to another computer over ssh."
        alert.addButton(withTitle: "Don’t Allow")
        alert.addButton(withTitle: "Allow")
        alert.beginSheetModal(for: window) { response in answer(response == .alertSecondButtonReturn) }
    }

    /// The notice at the top of the view, for a moment.
    func showNotice(_ text: String) {
        let label = subviews.lazy.compactMap { $0 as? CopyNotice }.first ?? CopyNotice(settings: settings)
        if label.superview == nil { addSubview(label) }
        label.stringValue = text
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 16, height: label.frame.height + 6)
        label.frame = NSRect(
            x: (bounds.width - size.width) / 2, y: titlebarHeight + 6, width: size.width, height: size.height)
        clipboard.noticeTimer?.invalidate()
        clipboard.noticeTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak label] _ in
            MainActor.assumeIsolated { label?.removeFromSuperview() }
        }
    }
}

/// "Copied 12 characters", in the colours of the find bar.
final class CopyNotice: NSTextField {
    init(settings: Settings) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .center
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        textColor = NSColor(settings.foreground)
        wantsLayer = true
        layer?.backgroundColor = NSColor(settings.palette[0]).cgColor
        layer?.borderColor = NSColor(settings.palette[8]).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The notice never takes a click from the terminal.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
