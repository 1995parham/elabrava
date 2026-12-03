import AppKit
import ElabravaCore

/// The find bar at the top of a terminal view (⌘F): a field for the text,
/// the count ("3 of 12"), the previous and next buttons and a close button.
/// The search is the core's `TerminalSearch`; the bar only turns keys and
/// clicks into its calls. Return and ⌘G go to the next match, toward the
/// older output; Shift-Return and ⇧⌘G to the previous one; Escape closes.
@MainActor
final class FindBar: NSView, NSTextFieldDelegate {
    let search: TerminalSearch
    let field = NSTextField()
    let count = NSTextField(labelWithString: "")
    /// The matches or the current one changed: the terminal draws again.
    var onChange: (() -> Void)?
    /// Escape or the close button.
    var onClose: (() -> Void)?
    /// A refresh after output is waiting, so a burst of output runs one.
    private var refreshing = false

    static let size = NSSize(width: 360, height: 34)

    init(search: TerminalSearch, settings: Settings) {
        self.search = search
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.backgroundColor = NSColor(settings.palette[0]).cgColor
        layer?.borderColor = NSColor(settings.palette[8]).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 7

        field.placeholderString = "Find"
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = NSColor(settings.foreground).withAlphaComponent(0.7)
        count.alignment = .right
        let previous = button("chevron.up", "Previous match (⇧⌘G)", #selector(previous(_:)))
        let next = button("chevron.down", "Next match (⌘G)", #selector(next(_:)))
        let close = button("xmark", "Close (Escape)", #selector(close(_:)))

        // Laid out by hand from the right: the bar has one size.
        let height = Self.size.height
        var right = Self.size.width - 6
        for item in [close, next, previous] {
            item.frame = NSRect(x: right - 24, y: (height - 22) / 2, width: 24, height: 22)
            right -= 26
        }
        count.frame = NSRect(x: right - 84, y: (height - 16) / 2, width: 80, height: 16)
        field.frame = NSRect(x: 8, y: (height - 24) / 2, width: right - 84 - 14, height: 24)
        for item in [field, count, previous, next, close] { addSubview(item) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // A click on the bar outside its controls stays on the bar: in the
    // terminal view under it, it would take the keys from the field and
    // reach the program as a click on the rows below.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseDragged(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = tip
        return button
    }

    // MARK: The search

    /// Finds `text`: the field shows it, and the newest match becomes the
    /// current one and scrolls into view.
    func find(_ text: String) {
        if field.stringValue != text { field.stringValue = text }
        search.find(text)
        search.reveal()
        changed()
    }

    @objc func next(_ sender: Any?) {
        search.next()
        changed()
    }

    @objc func previous(_ sender: Any?) {
        search.previous()
        changed()
    }

    @objc func close(_ sender: Any?) { onClose?() }

    /// The program wrote, or the terminal changed its size: the matches
    /// catch up a moment later, once for a burst of output. The moment is
    /// longer when a search takes long (`Search.refreshDelay`).
    func terminalChanged() {
        guard !refreshing, !search.query.isEmpty else { return }
        refreshing = true
        let delay = Search.refreshDelay(cost: search.cost)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshing = false
                self.search.refresh()
                self.changed()
            }
        }
    }

    private func changed() {
        count.stringValue = search.count
        onChange?()
    }

    // MARK: The field

    func controlTextDidChange(_ notification: Notification) { find(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        perform(selector, shift: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
    }

    /// A command of the field's keys: Return (and Option-Return) goes to the
    /// next match, with Shift to the previous one; Escape closes. False for a
    /// command the field does itself.
    func perform(_ selector: Selector, shift: Bool) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if shift { previous(nil) } else { next(nil) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close(nil)
            return true
        default:
            return false
        }
    }
}
