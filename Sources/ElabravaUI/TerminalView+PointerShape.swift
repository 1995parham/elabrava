import AppKit
import ElabravaCore

/// What the view keeps about the pointer's shape.
struct PointerShapeState {
    /// The shape the view last showed, or nil before the first.
    var shown: PointerShape?
    /// Whether the window is the one the person sees and types into
    /// (`BellWatch.inFront`): a tab behind, a window under another and a
    /// window of an inactive app neither set nor hide the pointer, and the
    /// quick terminal's panel does while it has the keys. False with no
    /// window; a test answers instead.
    var inFront: @MainActor (NSWindow?) -> Bool = { window in
        guard let window else { return false }
        return BellWatch.inFront(
            appActive: NSApp.isActive, windowKey: window.isKeyWindow, miniaturized: window.isMiniaturized,
            takesKeysWithoutActivating: window.styleMask.contains(.nonactivatingPanel))
    }
    /// Sets the pointer; a test records instead, so the person's pointer
    /// never changes. AppKit has no I-beam before the app object exists,
    /// as in a test that makes a view alone.
    var show: @MainActor (PointerShape) -> Void = { if NSApp != nil { NSCursor.shaped($0).set() } }
    /// Hides the pointer until the mouse moves; a test records instead.
    var hide: @MainActor () -> Void = { NSCursor.setHiddenUntilMouseMoves(true) }
}

/// The pointer's shape: the one a program asks for with OSC 22 (the I-beam
/// until it asks), the pointing hand over a link ⌘ hovers, and none while
/// typing (`[mouse] hide_while_typing`). The core picks the shape
/// (`PointerShape`); this only turns it into an `NSCursor`.
extension TerminalView {
    /// The pointer came into the view, or out of a subview over it.
    public override func cursorUpdate(with event: NSEvent) {
        updatePointer(force: true)
    }

    /// Shows the shape that holds now when it changed, or always with
    /// `force`, while the window is in front and the pointer is over the
    /// terminal and not over the find bar or the palette.
    func updatePointer(force: Bool = false) {
        let shape = PointerShape.shown(requested: terminal.pointerShape, overLink: links.hovered != nil)
        guard force || shape != pointerShapes.shown else { return }
        pointerShapes.shown = shape
        guard pointerIsOverTerminal else { return }
        pointerShapes.show(shape)
    }

    /// A key went to the program: the pointer hides until the mouse moves,
    /// only while the window is in front, so a test that types with no
    /// window never hides the person's pointer.
    func hidePointerWhileTyping() {
        if settings.hideWhileTyping, pointerShapes.inFront(window) { pointerShapes.hide() }
    }

    /// Whether the window is in front and the pointer is over the view and
    /// over none of its subviews; with no window, what `inFront` says, for
    /// the tests.
    private var pointerIsOverTerminal: Bool {
        guard pointerShapes.inFront(window) else { return false }
        guard let window else { return true }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return visibleRect.contains(point) && !subviews.contains { !$0.isHidden && $0.frame.contains(point) }
    }
}

extension NSCursor {
    /// The macOS pointer for a shape.
    static func shaped(_ shape: PointerShape) -> NSCursor {
        switch shape {
        case .arrow: .arrow
        case .text: .iBeam
        case .verticalText: .iBeamCursorForVerticalLayout
        case .pointingHand: .pointingHand
        case .crosshair: .crosshair
        case .contextualMenu: .contextualMenu
        case .dragLink: .dragLink
        case .dragCopy: .dragCopy
        case .openHand: .openHand
        case .closedHand: .closedHand
        case .notAllowed: .operationNotAllowed
        case .columnResize: .columnResize
        case .rowResize: .rowResize
        case .frameResize(let edge, let outwardOnly):
            .frameResize(position: position(edge), directions: outwardOnly ? .outward : .all)
        case .zoomIn: .zoomIn
        case .zoomOut: .zoomOut
        }
    }

    private static func position(_ edge: PointerShape.FrameEdge) -> FrameResizePosition {
        switch edge {
        case .top: .top
        case .left: .left
        case .bottom: .bottom
        case .right: .right
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
    }
}
