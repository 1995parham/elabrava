import AppKit
import ElabravaCore

/// A tab for one tmux window in control mode. ⌘W and the close button
/// ask before they kill the tmux window (`TmuxController.askToKill`); the
/// control socket's `close` kills it without asking, as it ends a shell.
/// Any other close (⇧⌘W, the end of control mode) leaves the window in tmux.
@MainActor
final class TmuxTabWindow: TerminalWindow {
    /// The tmux window it shows.
    var tmuxWindow = 0
    weak var controller: TmuxController?

    override func performClose(_ sender: Any?) {
        guard let controller else { return super.performClose(sender) }
        controller.askToKill(tmuxWindow)
    }

    /// The control socket's `close`: tmux kills the window, then the tab closes.
    func killWithoutAsking() {
        guard let controller else { return close() }
        controller.kill(tmuxWindow)
    }
}

/// The content of a tmux tab: the panes of one tmux window, each a
/// `TerminalView` at its place in tmux's layout, with a thin line in the
/// column or row that tmux keeps between two panes. The padding and the
/// title bar are around all of them, and the size that fits inside is the
/// size this client asks tmux for.
@MainActor
final class TmuxWindowView: NSView {
    private(set) var settings: Settings
    /// The panes by tmux id.
    private(set) var panes: [Int: TerminalView] = [:]
    private(set) var layout: TmuxLayout?
    /// Makes the view of a new pane.
    private let makePane: (Int) -> TerminalView
    /// The columns and rows that fit, when they change.
    var onGrid: ((Int, Int) -> Void)?
    private var cell: CGSize
    private var titlebar: NSKeyValueObservation?

    init(settings: Settings, makePane: @escaping (Int) -> TerminalView) {
        self.settings = settings
        self.makePane = makePane
        cell = TerminalFonts(settings, size: CGFloat(settings.fontSize)).cell
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// The panes of `layout`: new ones are made, gone ones removed, and
    /// every one is put at its place with its size.
    func apply(_ layout: TmuxLayout) {
        self.layout = layout
        let places = layout.panes
        let ids = Set(places.map(\.pane))
        for (id, view) in panes where !ids.contains(id) {
            view.removeFromSuperview()
            panes[id] = nil
        }
        for place in places where panes[place.pane] == nil {
            let view = makePane(place.pane)
            // A view draws past its bounds by default (macOS 14): a pane
            // filled its neighbours and the dividers with its background.
            view.clipsToBounds = true
            panes[place.pane] = view
            addSubview(view)
        }
        placePanes()
    }

    /// The pane views in tmux's order, from left to right and top to bottom.
    var ordered: [TerminalView] { (layout?.panes ?? []).compactMap { panes[$0.pane] } }

    /// The window's content goes under its transparent title bar.
    private var titlebarHeight: CGFloat { window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 0 }

    /// The top left of the grid: the padding, below the title bar.
    private var origin: CGPoint {
        let padding = CGFloat(settings.padding)
        return CGPoint(x: padding, y: padding + titlebarHeight)
    }

    /// A rectangle of cells, in this view's points.
    func rect(x: Int, y: Int, width: Int, height: Int) -> NSRect {
        NSRect(
            x: origin.x + CGFloat(x) * cell.width, y: origin.y + CGFloat(y) * cell.height,
            width: CGFloat(width) * cell.width, height: CGFloat(height) * cell.height)
    }

    private func placePanes() {
        for place in layout?.panes ?? [] {
            panes[place.pane]?.setPaneSize(
                columns: place.width, rows: place.height,
                frame: rect(x: place.x, y: place.y, width: place.width, height: place.height))
        }
        needsDisplay = true
    }

    /// The columns and rows inside the padding and below the title bar.
    var grid: (columns: Int, rows: Int) {
        let padding = CGFloat(settings.padding)
        let columns = Int((bounds.width - 2 * padding) / cell.width)
        let rows = Int((bounds.height - 2 * padding - titlebarHeight) / cell.height)
        return (max(columns, 2), max(rows, 1))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placePanes()
        guard window != nil else { return }
        let grid = grid
        onGrid?(grid.columns, grid.rows)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The tab bar comes and goes: the panes move below it.
        titlebar = window?.observe(\.contentLayoutRect) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let view = self else { return }
                view.setFrameSize(view.frame.size)
            }
        }
        if window != nil { setFrameSize(frame.size) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(settings.background).withAlphaComponent(CGFloat(settings.opacity)).setFill()
        dirtyRect.fill()
        // tmux keeps a column or a row between two panes: a thin line in its middle.
        NSColor(settings.foreground).withAlphaComponent(0.3).setFill()
        let line: CGFloat = 1
        for divider in layout?.dividers ?? [] {
            let cells =
                divider.vertical
                ? rect(x: divider.x, y: divider.y, width: 1, height: divider.length)
                : rect(x: divider.x, y: divider.y, width: divider.length, height: 1)
            let stroke =
                divider.vertical
                ? NSRect(x: cells.midX - line / 2, y: cells.minY, width: line, height: cells.height)
                : NSRect(x: cells.minX, y: cells.midY - line / 2, width: cells.width, height: line)
            stroke.fill()
        }
    }

    /// New settings for the panes and the padding around them.
    func apply(_ new: Settings) {
        settings = new
        cell = TerminalFonts(new, size: CGFloat(new.fontSize)).cell
        for view in panes.values { view.apply(new) }
        setFrameSize(frame.size)
    }
}
