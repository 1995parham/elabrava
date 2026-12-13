import AppKit
import ElabravaCore

/// What the view keeps for the scroll indicator.
struct ScrollIndicatorState {
    /// When it shows and where its knob is (core).
    var indicator = ScrollIndicator()
    /// The knob at the right edge, a subview.
    var view: ScrollIndicatorView?
    /// Fades the indicator when its time is up.
    var hideTimer: Timer?
    /// The clock, in seconds; a test sets its own.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
}

/// The scroll indicator (`[window] scrollbar`, the rules in
/// `docs/specs/scroll-indicator.md`): a subview at the right edge, over the
/// right padding. The library sends nothing when the viewport moves, so
/// the view looks at its scrollbar before each drawing (`viewWillDraw`),
/// which every move of the viewport asks for, and around each write of
/// output, so the knob follows output without showing for it. A change
/// of the knob redraws only the subview: the terminal's rows stay.
extension TerminalView {
    /// Makes the indicator, hidden until it has something to show.
    func connectScrollIndicator() {
        let view = ScrollIndicatorView()
        view.color = settings.foreground
        view.onScroll = { [weak self] row in self?.scrollIndicatorMoved { $0.terminal.scroll(toRow: row) } }
        view.onPage = { [weak self] pages in self?.scrollIndicatorMoved { $0.terminal.scroll(pages: pages) } }
        view.onDrag = { [weak self] on in
            guard let self else { return }
            scrolling.indicator.drag(on, now: scrolling.clock())
            showScrollIndicator()
        }
        addSubview(view)
        scrolling.view = view
        placeScrollIndicator()
    }

    public override func viewWillDraw() {
        followScroll()
        super.viewWillDraw()
    }

    /// Looks at the library's scrollbar: the knob follows it, and a move
    /// of the viewport that `output` did not make shows the indicator.
    func followScroll(output: Bool = false) {
        scrolling.indicator.mode = settings.scrollbar
        let now = scrolling.clock()
        guard scrolling.indicator.follow(terminal.scrollbar, now: now, output: output) else { return }
        showScrollIndicator()
    }

    /// Shows or hides the indicator for now, and fades it when its time is up.
    func showScrollIndicator() {
        guard let view = scrolling.view else { return }
        let now = scrolling.clock()
        let indicator = scrolling.indicator
        view.bar = indicator.bar
        view.hovered = indicator.pointerNear || indicator.dragging
        view.color = settings.foreground
        view.show(indicator.shows(at: now))
        scrolling.hideTimer?.invalidate()
        scrolling.hideTimer = nil
        guard let hides = indicator.hidesAt(after: now) else { return }
        scrolling.hideTimer = Timer.scheduledTimer(withTimeInterval: max(hides - now, 0), repeats: false) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.showScrollIndicator() }
        }
    }

    /// The indicator's place: the right edge, from below the title bar
    /// and the tab bar to the bottom.
    func placeScrollIndicator() {
        let top = titlebarHeight
        scrolling.view?.frame = NSRect(
            x: max(bounds.width - ScrollIndicatorView.width, 0), y: top, width: min(ScrollIndicatorView.width, bounds.width),
            height: max(bounds.height - top, 0))
        scrolling.view?.needsDisplay = true
    }

    /// The pointer moved to `point` of the view (nil: it left the view):
    /// near the right edge, the indicator shows. True when the point is
    /// on the indicator while it shows, so the move goes nowhere else.
    func scrollIndicatorPointer(at point: NSPoint?) -> Bool {
        let near = point.map { ScrollIndicator.isNearEdge(x: Double($0.x), width: Double(bounds.width)) } ?? false
        if scrolling.indicator.pointer(near: near, now: scrolling.clock()) { showScrollIndicator() }
        guard let point, let view = scrolling.view, view.shown else { return false }
        return view.frame.contains(point)
    }

    /// A drag or a click on the indicator moved the viewport.
    private func scrollIndicatorMoved(_ move: (TerminalView) -> Void) {
        leaveHints()
        move(self)
        followScroll()
        needsDisplay = true
        // The rows moved under the pointer, and the hovered block with them.
        blocksMoved()
    }
}
