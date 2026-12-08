import AppKit
import ElabravaCore

/// Does what a ⌘-click on a link asks for. The app opens with
/// `NSWorkspace`; a test gives its own, so no browser opens.
@MainActor
protocol LinkOpening {
    func open(_ target: Links.Target)
}

/// The browser or the mail app for a URL, the Finder for a file.
struct WorkspaceLinkOpener: LinkOpening {
    func open(_ target: Links.Target) {
        switch target {
        case .open(let url): NSWorkspace.shared.open(url)
        case .reveal(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

/// What the view keeps about the link under the pointer.
struct LinkState {
    /// The link under the pointer while ⌘ is held: it is underlined.
    var hovered: Link?
    /// The pointer's last place on the grid, for a ⌘ pressed with no move.
    var location: GridLocation?
    /// A ⌘-click opened a link: the drag and the release after it do nothing.
    var clicked = false
    var opener: any LinkOpening = WorkspaceLinkOpener()
}

/// Links: while ⌘ is held, the link under the pointer gets an underline and
/// the pointing hand (`updatePointer`), and an OSC 8 link whose text is not
/// its target shows the target as a tooltip; ⌘-click opens it. The core
/// finds the links and says what may open (`Links`).
extension TerminalView {
    /// The pointer is at `location` (nil: where it last was) with `flags`
    /// held: the link under it is hovered when ⌘ is one of them.
    func hoverLink(at location: GridLocation?, flags: NSEvent.ModifierFlags) {
        if let location { links.location = location }
        let link =
            settings.links && flags.contains(.command)
            ? links.location.flatMap(terminal.link(at:)).flatMap { linkAction($0) == nil ? nil : $0 } : nil
        guard link != links.hovered else { return }
        links.hovered = link
        toolTip = link?.hiddenTarget
        updatePointer()
        needsDisplay = true
    }

    /// ⌘ went down or up with the pointer still: the place comes from the
    /// window when the view is in one.
    func hoverLink(flags: NSEvent.ModifierFlags) {
        let location = window.map { gridLocation(inWindow: $0.mouseLocationOutsideOfEventStream) }
        hoverLink(at: location, flags: flags)
    }

    /// A ⌘-click on a link opens it; true when it did, and the click then
    /// does nothing else: no selection, nothing for the program.
    func openLink(_ event: NSEvent, at location: GridLocation) -> Bool {
        guard settings.links, event.modifierFlags.contains(.command), let link = terminal.link(at: location),
            let action = linkAction(link)
        else { return false }
        switch action {
        case .open(let target): links.opener.open(target)
        case .edit(let arguments, let folder): openEditor(arguments, folder: folder)
        case .copy, .paste: break
        }
        return true
    }

    /// What a click on `link` does: a URL's target, or for a file with a
    /// line, the editor or the Finder (`FileLocation.action`), only for a
    /// file of this Mac that is there. Nil when it does nothing.
    func linkAction(_ link: Link) -> Hints.Action? {
        guard let location = link.location else { return Links.target(link.url).map(Hints.Action.open) }
        let local = filesAreLocal
        let action = location.action(
            editor: settings.editor, folder: local ? terminal.folder : nil,
            exists: { local && FileManager.default.fileExists(atPath: $0) })
        switch action {
        case .edit(let arguments, let folder)?: return .edit(arguments: arguments, folder: folder)
        case .reveal(let url)?: return .open(.reveal(url))
        case nil: return nil
        }
    }

    /// The underline of the hovered link on one row, in the colour of the
    /// link's text; inside a right-to-left run it is mirrored as the text is.
    func drawLinkUnderline(_ row: [ElabravaCore.Cell], y: Int, runs: [Bidi.Run], top: CGFloat, left: CGFloat, on screen: RGB) {
        guard let link = links.hovered else { return }
        let pieces = Decoration.underline(.single, lineMetrics)
        for span in link.spans where span.row == y && row.indices.contains(span.columns.lowerBound) {
            let color = textColor(row[span.columns.lowerBound], on: screen)
            for part in Bidi.visualColumns(span.columns, in: runs) {
                for x in part {
                    draw(
                        pieces, in: CGRect(x: left + CGFloat(x) * cell.width, y: top, width: cell.width, height: cell.height),
                        color: color)
                }
            }
        }
    }
}
