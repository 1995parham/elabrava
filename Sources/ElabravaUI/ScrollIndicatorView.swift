import AppKit
import ElabravaCore

/// The scroll indicator: a thin knob at the right edge of a terminal that
/// shows where the viewport is in the history, as an overlay scroller
/// does (`[window] scrollbar`). The core decides when it shows and where
/// the knob is (`ScrollIndicator`); this view draws the knob in the
/// theme's foreground and turns a drag of the knob and a click on the track
/// into calls. While it shows it takes every mouse button itself, as the
/// find bar does, so no click reaches the program or the selection; while
/// it is hidden or fading it takes none.
@MainActor
final class ScrollIndicatorView: NSView {
    /// The width it takes from the right edge: the default padding's.
    static let width: CGFloat = 12
    /// The room above and below the track.
    static let inset: CGFloat = 3
    /// The knob's width, and while the pointer is near or drags it.
    static let knobWidth: CGFloat = 5
    static let wideKnobWidth: CGFloat = 8
    /// The room between the knob and the right edge.
    static let margin: CGFloat = 2
    /// How long the fade out takes, in seconds.
    static let fade: TimeInterval = 0.25

    /// The viewport's place; the knob follows it.
    var bar: Scrollbar? {
        didSet { if bar != oldValue { needsDisplay = true } }
    }
    /// The theme's foreground, which the knob and the track are drawn in.
    var color = RGB(red: 255, green: 255, blue: 255) {
        didSet { if color != oldValue { needsDisplay = true } }
    }
    /// The pointer is near: the track shows and the knob is wider.
    var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    /// Whether it shows now (or fades in); a fading one is not `shown`.
    private(set) var shown = false
    /// The knob was dragged so that its top is at this row of the history.
    var onScroll: ((Int) -> Void)?
    /// A click on the track: -1 a screen up, 1 a screen down.
    var onPage: ((Int) -> Void)?
    /// A drag of the knob began (true) or ended.
    var onDrag: ((Bool) -> Void)?
    /// While a drag lasts: the pointer's distance below the knob's top.
    private(set) var grab: Double?

    init() {
        super.init(frame: .zero)
        isHidden = true
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// The track's height: the view's, less the room above and below.
    var track: Double { Double(max(bounds.height - 2 * Self.inset, 0)) }

    /// The knob, from the track's top; nil with no history.
    var knob: Knob? { bar.flatMap { ScrollIndicator.knob($0, track: track) } }

    /// Shows it at once, or fades it out and then hides it, so the
    /// snapshot (`cacheDisplay`) and the clicks see only what shows.
    func show(_ on: Bool) {
        guard on != shown else { return }
        shown = on
        if on {
            isHidden = false
            alphaValue = 1
            return
        }
        guard window != nil else {
            alphaValue = 0
            isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fade
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.shown else { return }
                self.isHidden = true
            }
        }
    }

    // MARK: Clicks

    override func hitTest(_ point: NSPoint) -> NSView? { shown ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A press on the knob starts a drag; one above or below it moves a screen.
    override func mouseDown(with event: NSEvent) {
        guard let knob else { return }
        let y = place(of: event)
        let pages = ScrollIndicator.pages(at: y, knob: knob)
        if pages != 0 {
            onPage?(pages)
            return
        }
        grab = y - knob.top
        needsDisplay = true
        onDrag?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab, let bar else { return }
        onScroll?(ScrollIndicator.row(knobTop: place(of: event) - grab, bar: bar, track: track))
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        needsDisplay = true
        onDrag?(false)
    }

    // The other buttons stay here too: nothing reaches the program.
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

    /// The event's place down the track, in points.
    private func place(of event: NSEvent) -> Double {
        Double(convert(event.locationInWindow, from: nil).y - Self.inset)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let knob else { return }
        let wide = hovered || grab != nil
        let width = wide ? Self.wideKnobWidth : Self.knobWidth
        let left = bounds.width - Self.margin - width
        if wide {
            NSColor(color).withAlphaComponent(0.1).setFill()
            let track = NSRect(x: left, y: Self.inset, width: width, height: CGFloat(self.track))
            NSBezierPath(roundedRect: track, xRadius: width / 2, yRadius: width / 2).fill()
        }
        NSColor(color).withAlphaComponent(grab != nil ? 0.65 : wide ? 0.5 : 0.4).setFill()
        let place = NSRect(x: left, y: Self.inset + CGFloat(knob.top), width: width, height: CGFloat(knob.height))
        NSBezierPath(roundedRect: place, xRadius: width / 2, yRadius: width / 2).fill()
    }
}
