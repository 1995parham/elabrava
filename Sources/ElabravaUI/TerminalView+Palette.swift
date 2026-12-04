import AppKit
import ElabravaCore

/// The command palette over the top of the view, in the middle, below the
/// title bar and the tab bar. It is a subview, as the find bar is, so the
/// window keeps the keys and the snapshot shows it.
extension TerminalView {
    /// The open palette; nil when it is closed.
    var commandPalette: CommandPalette? { subviews.lazy.compactMap { $0 as? CommandPalette }.first }

    /// Opens the palette with `items` and `query`, or gives an open one the
    /// new text. `focus` gives its field the keys; the control socket's
    /// `palette` leaves them where they are, so an agent does not take them
    /// from the person. `placeholder` and `rank` make another list of it
    /// (⌘T's tmux sessions); an open palette keeps its own.
    @discardableResult
    func showPalette(
        items: [PaletteItem], recent: [String], query: String = "", focus: Bool,
        placeholder: String = CommandPalette.placeholder, rank: @escaping CommandPalette.Rank = CommandPalette.rank,
        onPick: @escaping (PaletteItem) -> Void
    ) -> CommandPalette {
        let palette: CommandPalette
        if let open = commandPalette {
            palette = open
            palette.filter(query)
        } else {
            palette = CommandPalette(items: items, recent: recent, settings: settings, placeholder: placeholder, rank: rank)
            palette.onClose = { [weak self] in self?.closePalette() }
            palette.onResize = { [weak self] in self?.placePalette() }
            palette.onPick = { [weak self] item in
                self?.closePalette()
                onPick(item)
            }
            addSubview(palette)
            palette.filter(query)
        }
        placePalette()
        if focus {
            window?.makeFirstResponder(palette.field)
            palette.field.currentEditor()?.selectedRange = NSRange(location: palette.field.stringValue.utf16.count, length: 0)
        }
        return palette
    }

    /// Closes the palette; the terminal gets the keys back when the palette
    /// had them.
    func closePalette() {
        guard let palette = commandPalette else { return }
        let focused = window?.firstResponder.map { $0 === palette.field || $0 === palette.field.currentEditor() } ?? false
        palette.onClose = nil
        palette.removeFromSuperview()
        if focused { window?.makeFirstResponder(self) }
        needsDisplay = true
    }

    /// The palette's place: the top middle, below the title bar and the tab
    /// bar, as wide as `CommandPalette.width` when the view has the room.
    func placePalette() {
        guard let palette = commandPalette else { return }
        let margin: CGFloat = 8
        let width = min(CommandPalette.width, max(bounds.width - 2 * margin, 0))
        let height = min(palette.preferredHeight, max(bounds.height - titlebarHeight - 2 * margin, CommandPalette.header))
        palette.frame = NSRect(x: (bounds.width - width) / 2, y: titlebarHeight + margin, width: width, height: height)
    }
}
