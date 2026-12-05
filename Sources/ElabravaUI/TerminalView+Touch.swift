import AppKit
import ElabravaCore

/// What the view keeps between the gestures of a finger on a touch screen.
struct TouchState {
    /// The rows a dragging finger moved and the text did not follow yet.
    var scroll = TouchScroll()
    /// A tap waits for the double tap to fail, so a double tap is not a tap too.
    var tap: NSClickGestureRecognizer?
    var doubleTap: NSClickGestureRecognizer?
}

/// A finger on a touch screen (macOS 27): a drag scrolls as the wheel
/// does, with the text following the finger; a tap gives the view the keys
/// and clicks for a program that asked for the mouse; a double tap selects
/// a word; a long press, then a drag, selects. `TouchGesture` decides.
///
/// The recognizers have a button mask of 0, so the mouse and the trackpad
/// never reach them: a trackpad's touches are indirect and stay the
/// wheel's and the clicks'. They hold the mouse events that AppKit makes
/// from the finger until they fail, so a gesture they take does not also
/// select or click. A touch on a subview (the find bar, the command
/// palette) is that subview's.
extension TerminalView: NSGestureRecognizerDelegate {
    func connectTouch() {
        let pan = NSPanGestureRecognizer(target: self, action: #selector(touchPanned(_:)))
        pan.buttonMask = 0
        if #available(macOS 27, *) {
            // One finger: two fingers are the system's.
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 1
        }
        let press = NSPressGestureRecognizer(target: self, action: #selector(touchPressed(_:)))
        press.buttonMask = 0
        let doubleTap = NSClickGestureRecognizer(target: self, action: #selector(touchTapped(_:)))
        doubleTap.buttonMask = 0
        doubleTap.numberOfClicksRequired = 2
        let tap = NSClickGestureRecognizer(target: self, action: #selector(touchTapped(_:)))
        tap.buttonMask = 0
        for recognizer in [pan, press, doubleTap, tap] as [NSGestureRecognizer] {
            // The default from macOS 27; before it, none.
            recognizer.allowedTouchTypes = .direct
            // After the button mask, which sets it for the buttons it names.
            recognizer.delaysPrimaryMouseButtonEvents = true
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        touch.tap = tap
        touch.doubleTap = doubleTap
    }

    // MARK: The recognizers' actions

    @objc private func touchPanned(_ recognizer: NSPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began: touchScrolled(began: true, down: recognizer.translation(in: self).y, at: point)
        case .changed: touchScrolled(began: false, down: recognizer.translation(in: self).y, at: point)
        default: break
        }
    }

    @objc private func touchPressed(_ recognizer: NSPressGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began: touched(.pressBegan, at: point)
        case .changed: touched(.pressMoved, at: point)
        case .ended, .cancelled: touched(.pressEnded, at: point)
        default: break
        }
    }

    @objc private func touchTapped(_ recognizer: NSClickGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        touched(recognizer.numberOfClicksRequired == 2 ? .doubleTap : .tap, at: recognizer.location(in: self))
    }

    // MARK: What a gesture does

    /// A dragging finger is `down` points below where it touched (the view
    /// is flipped); the rows go where the wheel's go.
    func touchScrolled(began: Bool, down: CGFloat, at point: NSPoint) {
        if began { touch.scroll.began() }
        let rows = touch.scroll.moved(to: Double(down), rowHeight: Double(cell.height))
        guard rows != 0 else { return }
        report(terminal.wheel(rows: rows, at: gridLocation(inView: point)))
        needsDisplay = true
    }

    /// A tap, a double tap or a long press at `point` of the view.
    func touched(_ gesture: TouchGesture, at point: NSPoint) {
        let location = gridLocation(inView: point)
        switch gesture.action(programHasMouse: terminal.reportsMouse) {
        case .focus:
            window?.makeFirstResponder(self)
        case .click:
            window?.makeFirstResponder(self)
            report(terminal.mouse(.press, button: .left, at: location))
            report(terminal.mouse(.release, button: .left, at: location))
        case .selectWord:
            terminal.selectWord(at: location)
            selectionFinished()
        case .startSelection:
            // A fresh press, never the second of a double click.
            terminal.clearSelection()
            pointer.location = location
            terminal.pressSelection(at: location, time: 0, interval: 0)
        case .extendSelection:
            pointer.location = location
            if terminal.dragSelection(to: location) != 0 { startAutoscroll() }
        case .endSelection:
            stopAutoscroll()
            terminal.releaseSelection(at: location)
            selectionFinished()
        }
        needsDisplay = true
    }

    /// Whether a touch at `point` of the view is the terminal's: not on a
    /// subview that shows (the find bar, the command palette).
    func ownsTouch(at point: NSPoint) -> Bool {
        !subviews.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    /// Whether an event may come from a finger: a direct touch, or a mouse
    /// event AppKit made from one. Every other mouse event and the
    /// trackpad's gestures stay out of the recognizers.
    static func mayBeTouch(_ event: NSEvent) -> Bool {
        switch event.type {
        case .directTouch: true
        // `subtype` is valid only for mouse events.
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: event.subtype == .touch
        default: false
        }
    }

    // MARK: NSGestureRecognizerDelegate

    public func gestureRecognizer(
        _ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent
    ) -> Bool {
        Self.mayBeTouch(event)
    }

    public func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldReceive touch: NSTouch) -> Bool {
        ownsTouch(at: touch.location(in: self))
    }

    public func gestureRecognizer(
        _ gestureRecognizer: NSGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: NSGestureRecognizer
    ) -> Bool {
        gestureRecognizer === touch.tap && otherGestureRecognizer === touch.doubleTap
    }
}
