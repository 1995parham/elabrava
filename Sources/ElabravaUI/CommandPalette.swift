import AppKit
import ElabravaCore

/// The command palette (⇧⌘P): a search field over a list of the menu's
/// actions, the open tabs and a few actions of its own, at the top of a
/// terminal view. The ranking is the core's `Palette`; the palette only
/// turns keys and clicks into its calls. Up and Down move, Return runs the
/// selected line, a click runs the line under it, Escape closes. A list
/// may turn the field into a prompt about the selected line (`ask`, the
/// agents view's reply), and Escape then goes back to the list. It is a
/// `GlassPanel`: interactive glass, concentric corners, and every mouse
/// button stays on it.
@MainActor
final class CommandPalette: GlassPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let field = NSTextField()
    let table = PaletteTable()
    let empty = NSTextField(labelWithString: "No matches")
    /// The lines below the list that show what the selected line is about
    /// (the agents view's pane); hidden while it has none.
    let preview = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private(set) var items: [PaletteItem]
    private let recent: [String]
    /// The ranking of the items for a query, with the recently used ids.
    typealias Rank = ([PaletteItem], String, [String]) -> [Palette.Row]
    /// The core's `Palette.rank` for the command palette, `TmuxPicker.rank`
    /// for ⌘T's list of tmux sessions.
    private let rank: Rank
    static let rank: Rank = { Palette.rank($0, query: $1, recent: $2) }
    static let placeholder = "Search actions and tabs"
    /// The lines the field's text finds, best first.
    private(set) var rows: [Palette.Row] = []
    private let colors: Colors
    /// A line was picked: the palette closes first, then it runs.
    var onPick: ((PaletteItem) -> Void)?
    /// The selected line changed (the keys, a click, a new query): its
    /// item, nil for none.
    var onSelect: ((PaletteItem?) -> Void)?
    /// Escape, or the window lost the keys.
    var onClose: (() -> Void)?
    /// Tab on the selected line: its item; nil leaves Tab to the field.
    var onTab: ((PaletteItem) -> Void)?
    /// ⌘⌫ (`deleteToBeginningOfLine:`) on the selected line: its item;
    /// true when it took the key, false (or nil) leaves the key to the
    /// field. The agents view dismisses the line's record.
    var onDelete: ((PaletteItem) -> Bool)?

    /// The field asks for text about the selected line (`ask`) instead of
    /// finding lines: what goes back when it ends.
    struct Asking {
        /// The query the list had.
        let query: String
        /// The list's placeholder.
        let placeholder: String
        /// Takes the text on Return; true ends the prompt, false keeps it.
        let send: (String) -> Bool
    }

    /// The prompt while the field asks; nil while it finds lines.
    private(set) var asking: Asking?
    private var resignObserver: NSObjectProtocol?

    static let width: CGFloat = 560
    static let rowHeight: CGFloat = 28
    /// The most lines it shows; more scroll.
    static let visibleRows = 10
    static let header: CGFloat = 44
    static let inset: CGFloat = 6
    static let radius: CGFloat = 9
    /// The height of a line of the preview.
    static let previewLine: CGFloat = 15

    struct Colors {
        let text: NSColor
        let dim: NSColor
        let match: NSColor
        let selection: NSColor
        /// The theme that shows, for a line's tint.
        let theme: Theme

        func tint(_ color: TabColors.Color?) -> NSColor? {
            color.map { NSColor($0.resolved(in: theme)) }
        }
    }

    init(
        items: [PaletteItem], recent: [String], settings: Settings, placeholder: String = CommandPalette.placeholder,
        rank: @escaping Rank = CommandPalette.rank
    ) {
        self.items = items
        self.recent = recent
        self.rank = rank
        colors = Colors(
            text: NSColor(settings.foreground), dim: NSColor(settings.foreground).withAlphaComponent(0.55),
            match: NSColor(settings.cursor),
            selection: NSColor(settings.selection.color).withAlphaComponent(CGFloat(settings.selection.alpha) / 255),
            theme: settings.theme)
        super.init(
            frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.header), radius: Self.radius, settings: settings)

        field.placeholderString = placeholder
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 15)
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        // The field keeps the keys; the list only shows and takes clicks.
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.onClick = { [weak self] row in
            // The prompt keeps its line: a click does nothing until it ends.
            guard let self, asking == nil else { return }
            select(row)
            pick(row)
        }
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        empty.textColor = colors.dim
        empty.isHidden = true
        preview.maximumNumberOfLines = 0
        preview.isHidden = true
        for item in [field, scroll, empty, preview] { content.addSubview(item) }
        filter("")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // The wheel on the palette outside its list stays on it: in the terminal
    // view under it, it would scroll the history or reach the program. The
    // list scrolls itself; `GlassPanel` keeps the clicks. The view's
    // `mouseMoved` skips the palette.
    override func scrollWheel(with event: NSEvent) {}

    /// The window it is in lost the keys (another tab, another app): the
    /// palette closes, as Spotlight does.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        guard let window else { return }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.onClose?() } }
    }

    /// The height for the lines it shows now.
    var preferredHeight: CGFloat {
        let lines = rows.isEmpty ? 1 : min(rows.count, Self.visibleRows)
        return Self.header + CGFloat(lines) * Self.rowHeight + previewHeight + Self.inset
    }

    /// The room the preview takes below the list: its lines and a margin
    /// above and below them; none while it is hidden.
    private var previewHeight: CGFloat {
        preview.isHidden ? 0 : CGFloat(previewLines) * Self.previewLine + 2 * Self.inset
    }

    private var previewLines = 0

    /// Shows `lines` below the list, each on one line cut with "…" at its
    /// end, in the dimmed text colour; no lines hide the preview.
    func showPreview(_ lines: [String]) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.minimumLineHeight = Self.previewLine
        paragraph.maximumLineHeight = Self.previewLine
        preview.attributedStringValue = NSAttributedString(
            string: lines.joined(separator: "\n"),
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: colors.dim,
                .paragraphStyle: paragraph,
            ])
        previewLines = lines.count
        preview.isHidden = lines.isEmpty
        needsLayout = true
        onResize?()
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 10, y: 9, width: bounds.width - 20, height: 26)
        scroll.frame = NSRect(
            x: Self.inset, y: Self.header, width: bounds.width - 2 * Self.inset,
            height: max(bounds.height - Self.header - previewHeight - Self.inset, 0))
        table.tableColumns.first?.width = scroll.contentSize.width
        empty.frame = NSRect(x: 18, y: Self.header + 5, width: bounds.width - 36, height: 18)
        preview.frame = NSRect(
            x: 16, y: scroll.frame.maxY + Self.inset, width: max(bounds.width - 32, 0),
            height: CGFloat(previewLines) * Self.previewLine)
    }

    // MARK: The list

    /// Shows the lines that `query` finds, the best one selected.
    func filter(_ query: String) {
        if field.stringValue != query { field.stringValue = query }
        rows = rank(items, query, recent)
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        select(rows.isEmpty ? -1 : 0)
        onResize?()
    }

    /// Adds lines that came later (tmux's, which are asked off the main
    /// thread), keeping the text and a line the person selected.
    func add(_ more: [PaletteItem]) {
        let ids = Set(items.map(\.id))
        let more = more.filter { !ids.contains($0.id) }
        guard !more.isEmpty else { return }
        let chosen = selected > 0 ? rows[selected].item.id : nil
        items += more
        rows = rank(items, field.stringValue, recent)
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        select(chosen.flatMap { id in rows.firstIndex { $0.item.id == id } } ?? (rows.isEmpty ? -1 : 0))
        onResize?()
    }

    /// Changes the lines with the ids of `changed` (the agents view marks a
    /// line answered), keeping the query and the selected line.
    func update(_ changed: [PaletteItem]) {
        let byID = Dictionary(changed.map { ($0.id, $0) }) { _, last in last }
        let chosen = rows.indices.contains(selected) ? rows[selected].item.id : nil
        items = items.map { byID[$0.id] ?? $0 }
        rows = rank(items, asking?.query ?? field.stringValue, recent)
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        select(chosen.flatMap { id in rows.firstIndex { $0.item.id == id } } ?? (rows.isEmpty ? -1 : 0))
        onResize?()
    }

    /// Takes the line with `id` out of the list, keeping the query and the
    /// selected place: the line after it, or the new last line. The
    /// selected line is told again (`onSelect`), as it changed.
    func remove(_ id: String) {
        guard let row = rows.firstIndex(where: { $0.item.id == id }) else { return }
        items.removeAll { $0.id == id }
        rows = rank(items, asking?.query ?? field.stringValue, recent)
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        select(min(row, rows.count - 1))
        onSelect?(rows.indices.contains(selected) ? rows[selected].item : nil)
        onResize?()
    }

    // MARK: The prompt

    /// The field asks for text about the selected line: it empties and
    /// shows `placeholder`, the list stays with its line selected and
    /// ignores the keys and clicks. Return gives the text to `send`, which
    /// says whether the prompt ends; Escape ends it with nothing sent.
    func ask(_ placeholder: String, send: @escaping (String) -> Bool) {
        if asking == nil {
            asking = Asking(query: field.stringValue, placeholder: field.placeholderString ?? "", send: send)
        }
        field.stringValue = ""
        field.placeholderString = placeholder
    }

    /// Back to the list, with its query and placeholder, the same line
    /// selected.
    func endAsking() {
        guard let asking else { return }
        self.asking = nil
        field.placeholderString = asking.placeholder
        field.stringValue = asking.query
        field.currentEditor()?.selectedRange = NSRange(location: asking.query.utf16.count, length: 0)
    }

    /// Called after `filter` changes the number of lines, to fit the height.
    var onResize: (() -> Void)?

    /// The selected line; -1 for none.
    var selected: Int { table.selectedRow }

    func select(_ row: Int) {
        guard rows.indices.contains(row) else {
            table.deselectAll(nil)
            return
        }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// Moves the selection by `step` lines, round from the last to the first.
    func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        let start = selected < 0 ? (step > 0 ? -1 : 0) : selected
        select(((start + step) % rows.count + rows.count) % rows.count)
    }

    /// Runs the line at `row`.
    func pick(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        onPick?(rows[row].item)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: PaletteCell.identifier, owner: nil) as? PaletteCell ?? PaletteCell()
        cell.show(rows[row], colors: colors)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PaletteRowView(selection: colors.selection)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        onSelect?(rows.indices.contains(selected) ? rows[selected].item : nil)
    }

    // MARK: The field

    func controlTextDidChange(_ notification: Notification) {
        guard asking == nil else { return }
        filter(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        perform(selector)
    }

    /// A command of the field's keys: Up and Down (and ⌃P and ⌃N) move,
    /// Page Up and Page Down move a page, Return runs, Tab goes to `onTab`,
    /// ⌘⌫ to `onDelete`, Escape closes. While the field asks (`ask`),
    /// Return sends, Escape goes back to the list and the moves do nothing
    /// (⌘⌫ is the field's own again). False for a command
    /// the field does itself.
    func perform(_ selector: Selector) -> Bool {
        if let asking { return performAsking(selector, asking) }
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            select(max(selected - Self.visibleRows, 0))
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            select(min(selected + Self.visibleRows, rows.count - 1))
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            pick(selected)
        case #selector(NSResponder.insertTab(_:)):
            guard let onTab else { return false }
            if rows.indices.contains(selected) { onTab(rows[selected].item) }
        case #selector(NSResponder.deleteToBeginningOfLine(_:)):
            guard let onDelete, rows.indices.contains(selected) else { return false }
            return onDelete(rows[selected].item)
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
        default:
            return false
        }
        return true
    }

    private func performAsking(_ selector: Selector, _ asking: Asking) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if asking.send(field.stringValue) { endAsking() }
        case #selector(NSResponder.cancelOperation(_:)):
            endAsking()
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
            #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)),
            #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)),
            #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }
}

/// The palette's list: a click runs the line under it at once, with no
/// tracking loop, and it never takes the keys from the field.
@MainActor
final class PaletteTable: NSTableView {
    var onClick: ((Int) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return }
        // The palette selects the line, or not: a prompt keeps its own.
        onClick?(row)
    }
}

/// A selected line in the theme's selection colour, whether or not the
/// list has the keys (it never does).
@MainActor
final class PaletteRowView: NSTableRowView {
    private let selection: NSColor

    init(selection: NSColor) {
        self.selection = selection
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func drawSelection(in dirtyRect: NSRect) {
        selection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
}

/// One line: its icon in its tint, the title with its matched letters in
/// the cursor colour and bold (in grey too for a dimmed line), the detail
/// in grey, the key equivalent at the right (in the tint when it has one).
@MainActor
final class PaletteCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("PaletteCell")
    static let iconSize: CGFloat = 16
    let icon = NSImageView()
    /// The icon when it is text (an emoji), or a symbol macOS does not have.
    let iconText = NSTextField(labelWithString: "")
    let title = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let shortcut = NSTextField(labelWithString: "")
    private var hasIcon = false

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        for label in [title, detail, shortcut, iconText] {
            label.lineBreakMode = .byTruncatingTail
            label.cell?.usesSingleLineMode = true
            addSubview(label)
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        iconText.alignment = .center
        shortcut.alignment = .right
        textField = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ row: Palette.Row, colors: CommandPalette.Colors) {
        title.attributedStringValue = Self.highlighted(
            row.item.title, row.titleMatches, font: .systemFont(ofSize: 13), color: row.item.dimmed ? colors.dim : colors.text,
            match: colors.match)
        detail.attributedStringValue = Self.highlighted(
            row.item.detail, row.detailMatches, font: .systemFont(ofSize: 11), color: colors.dim, match: colors.match)
        let tint = colors.tint(row.item.tint)
        shortcut.attributedStringValue = NSAttributedString(
            string: row.item.shortcut,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: tint == nil ? .regular : .medium),
                .foregroundColor: tint ?? colors.dim,
            ])
        showIcon(row.item.icon, tint: tint ?? colors.dim)
        needsLayout = true
    }

    private func showIcon(_ picture: PaletteIcon?, tint: NSColor) {
        hasIcon = picture != nil
        icon.image = nil
        iconText.stringValue = ""
        switch picture {
        case .image(let path)?:
            icon.image = Self.image(at: path)
            icon.contentTintColor = nil
            if icon.image == nil { iconText.stringValue = "?" }
        case .symbol(let name)?:
            let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            {
                icon.image = symbol
                icon.contentTintColor = tint
            } else {
                iconText.attributedStringValue = NSAttributedString(
                    string: name, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: tint])
            }
        case .text(let text)?:
            iconText.attributedStringValue = NSAttributedString(
                string: text, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: tint])
        case nil:
            break
        }
    }

    /// Image files read once per launch, by their path as the rule gives it.
    private static var images: [String: NSImage] = [:]

    static func image(at path: String) -> NSImage? {
        if let image = images[path] { return image }
        guard let image = NSImage(contentsOfFile: (path as NSString).expandingTildeInPath) else { return nil }
        images[path] = image
        return image
    }

    /// `text` with the graphemes at `matches` bold and in `match`.
    static func highlighted(_ text: String, _ matches: [Int], font: NSFont, color: NSColor, match: NSColor)
        -> NSAttributedString
    {
        let string = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        for range in Fuzzy.utf16Ranges(of: matches, in: text) {
            string.addAttributes([.font: bold, .foregroundColor: match], range: range)
        }
        return string
    }

    override func layout() {
        super.layout()
        let height: CGFloat = 18
        let y = (bounds.height - height) / 2
        // A label's text sits 2 points in from each side.
        let shortcutWidth = shortcut.stringValue.isEmpty ? 0 : ceil(shortcut.attributedStringValue.size().width) + 6
        shortcut.frame = NSRect(x: bounds.width - shortcutWidth - 10, y: y, width: shortcutWidth, height: height)
        let right = shortcut.frame.minX - (shortcutWidth > 0 ? 12 : 0)
        let left: CGFloat = hasIcon ? 10 + Self.iconSize + 8 : 10
        let iconFrame = NSRect(x: 10, y: (bounds.height - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize)
        icon.frame = iconFrame
        iconText.frame = NSRect(x: 6, y: y, width: Self.iconSize + 8, height: height)
        let titleWidth = min(ceil(title.attributedStringValue.size().width) + 6, right - left)
        title.frame = NSRect(x: left, y: y, width: max(titleWidth, 0), height: height)
        let detailX = title.frame.maxX + 8
        detail.frame = NSRect(x: detailX, y: y, width: max(right - detailX, 0), height: height)
    }
}
