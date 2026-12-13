import AppKit
import ElabravaCore

/// What the view keeps about the command blocks.
struct BlockState {
    /// The id of the block under the pointer (`CommandBlock.id`).
    var hovered: Int?
    /// The rows of the viewport that its bar was last drawn on, drawn again
    /// when it goes.
    var drawnRows: ClosedRange<Int>?
    /// Where the pointer was last, in the view; nil after it left.
    var point: NSPoint?
    /// A click on a bar showed the menu: the drag and the release after it
    /// do nothing.
    var clicked = false
    /// Shows a block's menu at an event; a test records instead, so no
    /// menu tracks the mouse.
    var showMenu: @MainActor (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
    /// Where Run Again's bytes go instead of the program; a test reads them.
    var input: ((Data) -> Void)?
    /// Opens Ask Agent's tab beside this one; the factory sets it, a test records.
    var openAgent: ((CommandBlockAgent.Launch) -> Void)?
}

/// Command blocks (`[command_output] blocks`): each finished command, from
/// its prompt row to its last row of output (`CommandBlock`), gets a bar in
/// the left padding while the pointer is over it, green or red by its exit
/// status. A click on the bar, or a right click in the block, shows a menu
/// of the Edit menu's command items for that command. The core finds the
/// blocks; this draws the bar and shows the menu. A program that asked for
/// the mouse gets the clicks, as before.
extension TerminalView {
    // MARK: The pointer

    /// The pointer is at `point` of the view (nil: it left): the block under
    /// it gets the bar, only while the window is in front and the pointer is
    /// over no subview, as for the pointer's shape.
    func hoverBlock(at point: NSPoint?) {
        blocks.point = point
        let id = point.flatMap { pointerOverTerminal(at: $0) ? block(at: $0)?.id : nil }
        guard id != blocks.hovered else { return }
        blocks.hovered = id
        redrawBlockBar()
    }

    /// Output or a scroll may have moved the blocks: the one under the
    /// pointer is found again, and its bar follows its rows.
    func blocksMoved() {
        guard blocks.hovered != nil else { return }
        hoverBlock(at: blocks.point)
        if hoveredBlock?.rows != blocks.drawnRows { redrawBlockBar() }
    }

    /// A click on a block's bar in the left padding (`anywhere` false), or
    /// a right click anywhere in a block (`anywhere` true), shows its menu;
    /// true when it did.
    func showBlockMenu(_ event: NSEvent, anywhere: Bool) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        guard anywhere || point.x < gridOrigin.x, let block = block(at: point), let menu = blockMenu(block) else {
            return false
        }
        blocks.showMenu(menu, event, self)
        return true
    }

    /// The block at `point` of the view, by its row: none while blocks are
    /// off, on the alternate screen, or outside the grid's rows.
    func block(at point: NSPoint) -> CommandBlock? {
        guard settings.commandBlocks else { return nil }
        return commandLog.block(atViewportRow: Int(gridLocation(inView: point).y.rounded(.down)), in: terminal)
    }

    /// Whether the window is in front and no subview (the find bar, the
    /// palette) is at `point`; with no window, what `inFront` says.
    private func pointerOverTerminal(at point: NSPoint) -> Bool {
        pointerShapes.inFront(window) && !subviews.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    // MARK: The menu

    /// The menu of `block`: its command line and how it ended, then the
    /// actions. Each item names the block by its id, and the view's
    /// validation decides which are on. Nil when the log no longer keeps it.
    func blockMenu(_ block: CommandBlock) -> NSMenu? {
        guard let index = commandLog.index(of: block.id), let command = commandLog.commands.dropFirst(index).first
        else { return nil }
        let menu = NSMenu(title: "Command")
        let line = ProgramText.cleaned(command.command.split(whereSeparator: \.isNewline).joined(separator: " "))
        let shown = line.count > BlockBarStyle.titleLength ? String(line.prefix(BlockBarStyle.titleLength - 1)) + "…" : line
        let status = command.exitCode.map { "Exit status \($0)" } ?? "No exit status"
        for title in [shown.isEmpty ? "Command" : shown, status + " · " + CommandBlockText.duration(command.seconds)] {
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false
        }
        var actions: [(String, Selector)?] = [
            nil, ("Copy Command", #selector(copyCommandLine(_:))), ("Copy Output", #selector(copyCommandOutput(_:))),
            ("Copy with Colours", #selector(copyWithColors(_:))),
            ("Copy Command and Output", #selector(copyCommandAndOutput(_:))),
            ("Copy as Markdown", #selector(copyCommandAsMarkdown(_:))), nil,
            ("Select Output", #selector(selectCommandOutput(_:))), ("Run Again", #selector(runCommandAgain(_:))),
        ]
        if !settings.commandAgent.isEmpty { actions += [nil, ("Ask Agent", #selector(askAgentAboutCommand(_:)))] }
        for action in actions {
            guard let (title, selector) = action else {
                menu.addItem(.separator())
                continue
            }
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = block.id
        }
        return menu
    }

    // MARK: Drawing

    /// The block under the pointer and its rows in the viewport, while it shows.
    private var hoveredBlock: (block: CommandBlock, rows: ClosedRange<Int>)? {
        guard settings.commandBlocks, let id = blocks.hovered else { return nil }
        return commandLog.shownBlock(id, in: terminal)
    }

    /// The bar beside the block under the pointer, over its prompt's mark,
    /// in the theme's green or red (`CommandBlock.color`).
    func drawBlockBar(origin: CGPoint) {
        guard let (block, rows) = hoveredBlock else { return }
        NSColor(CommandBlock.color(failed: block.failed, palette: settings.palette, foreground: settings.foreground))
            .setFill()
        let x = blockBarLeft
        let top = origin.y + CGFloat(rows.lowerBound) * cell.height
        let height = CGFloat(rows.count) * cell.height
        let width = BlockBarStyle.width
        NSBezierPath(
            roundedRect: CGRect(x: x, y: top + 1, width: width, height: max(height - 2, 1)), xRadius: width / 2,
            yRadius: width / 2
        ).fill()
    }

    /// The left edge of the bar: it ends where a prompt's mark ends.
    private var blockBarLeft: CGFloat { max(gridOrigin.x - PromptMarkStyle.gap - BlockBarStyle.width, 0) }

    /// Marks the left padding of the rows where the bar was and where it
    /// is now for drawing: only those strips, not the rows' text
    /// (`drawsRow` skips a row whose text is not in the area drawn).
    private func redrawBlockBar() {
        let rows = hoveredBlock?.rows
        for range in [blocks.drawnRows, rows].compactMap(\.self) { setNeedsDisplay(blockBarRect(range)) }
        blocks.drawnRows = rows
    }

    /// The strip of the left padding beside `rows` of the viewport, up to
    /// the bar's right edge.
    func blockBarRect(_ rows: ClosedRange<Int>) -> CGRect {
        let top = rowRect(rows.lowerBound).minY
        return CGRect(x: 0, y: top, width: blockBarLeft + BlockBarStyle.width, height: rowRect(rows.upperBound).maxY - top)
    }
}

/// The size of a block's bar and of its menu's title.
enum BlockBarStyle {
    /// Points wide: a little wider than a prompt's mark, which it covers.
    static let width: CGFloat = 3
    /// The most characters of the command line in the menu's title.
    static let titleLength = 60
}
