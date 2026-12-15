import AppKit
import ElabravaCore

/// Find in the terminal: the find bar over the top right of the view, and
/// the matches drawn under their text. A match in a right-to-left run is
/// drawn where its letters show (`Bidi.visualSpans`), as the
/// selection is.
extension TerminalView {
    /// The open find bar; nil when it is closed.
    var findBar: FindBar? { subviews.lazy.compactMap { $0 as? FindBar }.first }

    /// ⌘F: opens the find bar, or selects its text when it is open, and
    /// gives it the keys.
    @objc func showFindBar(_ sender: Any?) {
        let bar = openFindBar()
        window?.makeFirstResponder(bar.field)
        bar.field.selectText(nil)
    }

    /// ⌘G: the next match, toward the older output.
    @objc func findNext(_ sender: Any?) { findBar?.next(sender) }

    /// ⇧⌘G: the previous match.
    @objc func findPrevious(_ sender: Any?) { findBar?.previous(sender) }

    /// Opens the find bar with `text` and its matches, for the control
    /// socket's `search` with `show`; with `regex` the bar's `.*` is on.
    /// The keys stay where they are, so an agent does not take them from
    /// the person.
    func showFind(_ text: String, regex: Bool = false) {
        let bar = openFindBar()
        bar.regexButton.state = regex ? .on : .off
        bar.find(text)
    }

    /// Closes the find bar; the terminal gets the keys back.
    func closeFindBar() {
        guard let bar = findBar else { return }
        let focused = window?.firstResponder.map { $0 === bar.field || $0 === bar.field.currentEditor() } ?? false
        bar.removeFromSuperview()
        if focused { window?.makeFirstResponder(self) }
        needsDisplay = true
    }

    private func openFindBar() -> FindBar {
        if let bar = findBar { return bar }
        let bar = FindBar(search: TerminalSearch(terminal), settings: settings)
        bar.onChange = { [weak self] in self?.needsDisplay = true }
        bar.onClose = { [weak self] in self?.closeFindBar() }
        addSubview(bar)
        placeFindBar()
        return bar
    }

    /// The bar's place: the top right, below the title bar and the tab bar.
    /// The search learns which cells it covers, to scroll a match out from
    /// under it.
    func placeFindBar() {
        guard let bar = findBar else { return }
        let margin: CGFloat = 6
        bar.frame = NSRect(
            x: max(bounds.width - FindBar.size.width - margin, 0), y: titlebarHeight + margin,
            width: min(FindBar.size.width, bounds.width), height: FindBar.size.height)
        let origin = gridOrigin
        bar.search.cover = SearchCover(
            left: Double(bar.frame.minX - origin.x), bottom: Double(bar.frame.maxY - origin.y),
            cellWidth: Double(cell.width), cellHeight: Double(cell.height))
    }

    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placeFindBar()
        placePalette()
        placeNotificationsBanner()
        placeSecretPanels()
    }

    /// The highlights of a row of the viewport, in the search colours: the
    /// current match in its own colour.
    func fillMatches(_ highlights: [SearchHighlight], runs: [Bidi.Run], layouts: [Bidi.Layout], top: CGFloat, left: CGFloat) {
        for highlight in highlights {
            let color = highlight.current ? settings.searchCurrent : settings.searchMatch
            NSColor(color.color).withAlphaComponent(CGFloat(color.alpha) / 255).setFill()
            for part in Bidi.visualSpans(highlight.columns, in: runs, layouts: layouts) {
                CGRect(
                    x: left + CGFloat(part.lowerBound) * cell.width, y: top,
                    width: CGFloat(part.upperBound - part.lowerBound) * cell.width, height: cell.height
                ).fill(using: .sourceOver)
            }
        }
    }

}
