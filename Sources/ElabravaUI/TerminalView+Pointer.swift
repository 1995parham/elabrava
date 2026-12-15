import AppKit
import Carbon.HIToolbox
import ElabravaCore

/// What the view keeps between the events of the mouse and the trackpad.
struct PointerState {
    /// The fractions of rows a trackpad sent and the viewport did not move yet.
    var scroll = ScrollAccumulator()
    /// The button went down for a program that asked for the mouse.
    var reporting = false
    /// The button went down with Shift: the end of the selection that
    /// stays while the drag extends it.
    var anchor: GridPoint?
    /// Where the drag is now, for the autoscroll timer.
    var location = GridLocation(x: 0, y: 0)
    /// Where the bytes for the program go instead of the pty; a test reads them.
    var output: ((Data) -> Void)?
    /// Scrolls while a selecting drag is above or below the grid.
    var autoscroll: Timer?
    /// Where a single click with no modifier went down, for a click on the
    /// prompt's input (`TerminalView+PromptClick`); nil for any other press.
    var click: GridLocation?
}

/// The history and the selection by the mouse, the trackpad and the keys:
/// the wheel and Shift-Page Up/Down scroll, a drag selects, ⌘C copies. When
/// a program asked for the mouse, the clicks and the wheel go to it, and a
/// drag with Option still selects.
extension TerminalView: NSMenuItemValidation {
    // MARK: Scrolling

    public override func scrollWheel(with event: NSEvent) {
        leaveHints()
        if event.phase == .began || event.momentumPhase == .began { pointer.scroll.reset() }
        let rows = pointer.scroll.rows(
            delta: Double(event.scrollingDeltaY), precise: event.hasPreciseScrollingDeltas, rowHeight: Double(cell.height))
        guard rows != 0 else { return }
        report(terminal.wheel(rows: rows, at: location(of: event), modifiers: modifiers(of: event)))
        needsDisplay = true
        // The rows moved under the pointer, and the hovered link and block with them.
        if links.hovered != nil { hoverLink(at: location(of: event), flags: event.modifierFlags) }
        blocksMoved()
    }

    /// Shift-Page Up and Shift-Page Down move the viewport a screen; true
    /// when the key was one of them and the viewport moved. On the
    /// alternate screen they go to the program as Page Up and Page Down.
    func scrollKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift), !flags.contains(.control), !flags.contains(.option) else { return false }
        let pages: Int
        switch Int(event.keyCode) {
        case kVK_PageUp: pages = -1
        case kVK_PageDown: pages = 1
        default: return false
        }
        guard terminal.scrollPage(pages) else { return false }
        needsDisplay = true
        return true
    }

    // MARK: Clicks and drags

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        leaveHints()
        let location = location(of: event)
        links.clicked = openLink(event, at: location)
        if links.clicked { return }
        blocks.clicked = !sendsMouse(event) && showBlockMenu(event, anywhere: false)
        if blocks.clicked { return }
        pointer.location = location
        pointer.reporting = sendsMouse(event)
        pointer.anchor = nil
        pointer.click = nil
        if pointer.reporting {
            return report(terminal.mouse(.press, button: .left, at: location, modifiers: modifiers(of: event)))
        }
        if event.modifierFlags.contains(.shift) {
            pointer.anchor = terminal.extendSelection(to: location)
        } else {
            terminal.pressSelection(at: location, time: event.timestamp, interval: NSEvent.doubleClickInterval)
            if event.clickCount == 1, !hasModifiers(event) { pointer.click = location }
        }
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        if links.clicked || blocks.clicked { return }
        let location = location(of: event)
        pointer.location = location
        if pointer.reporting {
            return report(terminal.mouse(.motion, button: .left, at: location, modifiers: modifiers(of: event)))
        }
        if let anchor = pointer.anchor {
            terminal.extendSelection(from: anchor, to: location)
        } else if terminal.dragSelection(to: location) != 0 {
            startAutoscroll()
        }
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        if links.clicked || blocks.clicked {
            links.clicked = false
            blocks.clicked = false
            return
        }
        let location = location(of: event)
        stopAutoscroll()
        if pointer.reporting {
            pointer.reporting = false
            return report(terminal.mouse(.release, button: .left, at: location, modifiers: modifiers(of: event)))
        }
        terminal.releaseSelection(at: location)
        selectionFinished()
        clickedPrompt(at: location)
        needsDisplay = true
    }

    /// The pointer moved with no button held: the core sends it only to a
    /// program in any-event tracking (mode 1003), once per cell. Near the
    /// right edge it shows the scroll indicator; over the command palette
    /// or the indicator it goes nowhere else.
    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if scrollIndicatorPointer(at: point) { return }
        if let palette = commandPalette, palette.frame.contains(point) { return }
        let location = location(of: event)
        hoverLink(at: location, flags: event.modifierFlags)
        hoverBlock(at: point)
        report(terminal.hover(at: location, modifiers: modifiers(of: event)))
    }

    /// The pointer left the view: no block is under it, and it is not
    /// near the scroll indicator.
    public override func mouseExited(with event: NSEvent) {
        hoverBlock(at: nil)
        _ = scrollIndicatorPointer(at: nil)
    }

    /// A right click goes to a program that asked for the mouse; else, in
    /// a command block, it shows the block's menu.
    public override func rightMouseDown(with event: NSEvent) {
        guard sendsMouse(event) else {
            if showBlockMenu(event, anywhere: true) { return }
            return super.rightMouseDown(with: event)
        }
        report(terminal.mouse(.press, button: .right, at: location(of: event), modifiers: modifiers(of: event)))
    }

    public override func rightMouseUp(with event: NSEvent) {
        guard sendsMouse(event) else { return super.rightMouseUp(with: event) }
        report(terminal.mouse(.release, button: .right, at: location(of: event), modifiers: modifiers(of: event)))
    }

    public override func otherMouseDown(with event: NSEvent) {
        guard sendsMouse(event) else { return super.otherMouseDown(with: event) }
        report(terminal.mouse(.press, button: .middle, at: location(of: event), modifiers: modifiers(of: event)))
    }

    public override func otherMouseUp(with event: NSEvent) {
        guard sendsMouse(event) else { return super.otherMouseUp(with: event) }
        report(terminal.mouse(.release, button: .middle, at: location(of: event), modifiers: modifiers(of: event)))
    }

    /// A drag past the top or the bottom scrolls one row a tick, and the
    /// selection follows, until the pointer comes back or the button goes up.
    func startAutoscroll() {
        guard pointer.autoscroll == nil else { return }
        pointer.autoscroll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let view = self else { return }
                if view.terminal.autoscrollSelection(at: view.pointer.location) == 0 { view.stopAutoscroll() }
                view.needsDisplay = true
            }
        }
    }

    func stopAutoscroll() {
        pointer.autoscroll?.invalidate()
        pointer.autoscroll = nil
    }

    // MARK: Copy

    @objc public func copy(_ sender: Any?) {
        guard let text = terminal.selectedText, !text.isEmpty else { return }
        put(text)
    }

    @objc public override func selectAll(_ sender: Any?) {
        terminal.selectAll(in: commandLog)
        needsDisplay = true
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copy(_:)) { return terminal.selectionRange != nil }
        if menuItem.action == #selector(copyWithColors(_:)) { return canCopyWithColors(menuItem) }
        if let enabled = validateCommandOutput(menuItem) { return enabled }
        if menuItem.action == #selector(fillPassword(_:)) {
            return onFillPassword != nil && settings.secrets.keychain && secretPanel == nil
        }
        if menuItem.action == #selector(findNext(_:)) || menuItem.action == #selector(findPrevious(_:)) {
            return findBar?.search.matches.isEmpty == false
        }
        return true
    }

    // MARK: Drawing

    /// The selection's colour over the selected cells of a row, under the
    /// text, on the screen's `background` at full alpha. `span` is where
    /// the cells show, in cells (`Bidi.visualSpans`).
    func fillSelection(_ span: Range<Double>, top: CGFloat, left: CGFloat, on background: RGB) {
        NSColor(settings.selection.color).withAlphaComponent(CGFloat(settings.selection.alpha) / 255).setFill()
        let place = CGRect(
            x: left + CGFloat(span.lowerBound) * cell.width, y: top,
            width: CGFloat(span.upperBound - span.lowerBound) * cell.width, height: cell.height)
        place.fill(using: .sourceOver)
        coverBackground(place, with: background)
    }

    // MARK: Helpers

    /// Whether a click goes to the program: it asked for the mouse, and
    /// Option is not down (Option and a drag select all the same).
    private func sendsMouse(_ event: NSEvent) -> Bool {
        terminal.reportsMouse && !event.modifierFlags.contains(.option)
    }

    /// Bytes from the mouse or a finger for the program: to the pty, or
    /// to `pointer.output` in a test.
    func report(_ data: Data) {
        guard !data.isEmpty else { return }
        if let output = pointer.output { output(data) } else { pty?.write(data) }
    }

    /// The event's place on the grid, in cells from the grid's top left.
    private func location(of event: NSEvent) -> GridLocation { gridLocation(inWindow: event.locationInWindow) }

    /// A point of the window as a place on the grid.
    func gridLocation(inWindow point: NSPoint) -> GridLocation { gridLocation(inView: convert(point, from: nil)) }

    /// A point of the view as a place on the grid.
    func gridLocation(inView point: NSPoint) -> GridLocation {
        let padding = CGFloat(settings.padding)
        return GridGeometry(cellWidth: Double(cell.width), cellHeight: Double(cell.height))
            .location(x: Double(point.x - padding), y: Double(point.y - padding - titlebarHeight))
    }

    /// Whether Shift, Control, Option or Command is down.
    private func hasModifiers(_ event: NSEvent) -> Bool {
        !event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty
    }

    private func modifiers(of event: NSEvent) -> Terminal.Modifiers {
        let flags = event.modifierFlags
        var modifiers: Terminal.Modifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }
}
