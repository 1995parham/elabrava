import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The view's mouse and wheel handling, with events made in the test: no
/// window, no window server, no shell.
@MainActor @Suite struct TerminalViewPointerTests {
    init() { TerminalFonts.register() }

    /// A view of 40 by 5 cells with `lines` numbered lines written to it.
    private func view(lines: Int) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 5 * view.cell.height + 2 * padding))
        view.terminal.write((1...lines).map { "line \($0) سلام" }.joined(separator: "\r\n"))
        return view
    }

    /// An event at the middle of a cell. Without a window, a location is
    /// in the view's own space, which is flipped, so y counts from the bottom.
    private func mouse(
        _ type: NSEvent.EventType, _ view: TerminalView, column: Double, row: Double, clicks: Int = 1,
        time: TimeInterval = 1, flags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        let padding = CGFloat(Settings.standard.padding)
        let x = padding + CGFloat(column) * view.cell.width
        let y = padding + CGFloat(row) * view.cell.height
        return NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: flags, timestamp: time,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func wheel(_ amount: Int32, units: CGScrollEventUnit) -> NSEvent {
        NSEvent(
            cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0)!)!
    }

    @Test func theWheelAndTheTrackpadScrollTheHistory() {
        let view = view(lines: 20)
        #expect(view.terminal.screen().lines.first == "line 16 سلام")
        view.scrollWheel(with: wheel(1, units: .line))
        #expect(view.terminal.screen().lines.first == "line 13 سلام")
        // The control socket still reads the bottom.
        #expect(view.screen.lines.first == "line 16 سلام")
        // A trackpad: points, added into rows.
        view.scrollWheel(with: wheel(Int32(view.cell.height * 2), units: .pixel))
        #expect(view.terminal.screen().lines.first == "line 11 سلام")
        view.scrollWheel(with: wheel(-100, units: .line))
        #expect(view.terminal.screen().lines.first == "line 16 سلام")
    }

    @Test func aDragSelectsAndADoubleClickSelectsAWord() {
        let view = view(lines: 3)
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 0.2, row: 0.5))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 11.8, row: 1.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 11.8, row: 1.5))
        #expect(view.terminal.selectedText == "line 1 سلام\nline 2 سلام")
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 8.5, row: 2.5, time: 5))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 8.5, row: 2.5, time: 5))
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 8.5, row: 2.5, clicks: 2, time: 5.1))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 8.5, row: 2.5, clicks: 2, time: 5.1))
        #expect(view.terminal.selectedText == "سلام")
        // Shift-click extends it to the start of the row.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 0.2, row: 2.5, time: 9, flags: .shift))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 0.2, row: 2.5, time: 9, flags: .shift))
        #expect(view.terminal.selectedText == "line 3 سلام")
    }

    @Test func aShiftDragKeepsTheAnchorWhenItCrossesIt() {
        let view = view(lines: 1)
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 5.5, row: 0.5, time: 1))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 5.5, row: 0.5, time: 1))
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 5.5, row: 0.5, clicks: 2, time: 1.1))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 5.5, row: 0.5, clicks: 2, time: 1.1))
        #expect(view.terminal.selectedText == "1")
        // Shift-click before it: "1" is the anchor. Then drag past it.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 2.5, row: 0.5, time: 5, flags: .shift))
        #expect(view.terminal.selectedText == "ne 1")
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 3.5, row: 0.5, time: 5.1, flags: .shift))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 6.5, row: 0.5, time: 5.2, flags: .shift))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 6.5, row: 0.5, time: 5.3, flags: .shift))
        #expect(
            view.terminal.selectionRange == SelectionRange(start: GridPoint(column: 5, row: 0), end: GridPoint(column: 6, row: 0))
        )
    }

    @Test func optionSelectsWhenAProgramHasTheMouse() {
        let view = view(lines: 3)
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        // A plain drag goes to the program (there is none here), not to the selection.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 0.2, row: 0.5))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 3.8, row: 0.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 3.8, row: 0.5))
        #expect(view.terminal.selectedText == nil)
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 0.2, row: 0.5, flags: .option))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 3.8, row: 0.5, flags: .option))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 3.8, row: 0.5, flags: .option))
        #expect(view.terminal.selectedText == "line")
    }

    @Test func aMoveWithNoButtonGoesToAnyEventTrackingOncePerCell() {
        let view = view(lines: 3)
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        // The view watches the motion while its window has the keys.
        let area = view.trackingAreas.first { $0.options.contains(.mouseMoved) }
        #expect(area?.options.contains(.inVisibleRect) == true)
        #expect(area?.options.contains(.activeInKeyWindow) == true)
        // No program asked: nothing.
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 2.5, row: 3.5))
        #expect(sent.isEmpty)
        // Press tracking: no motion without a button.
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 4.5, row: 3.5))
        #expect(sent.isEmpty)
        view.terminal.write("\u{1b}[?1003h")
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 2.5, row: 3.5))
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 2.8, row: 3.2))
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 5.5, row: 3.5))
        #expect(sent == "\u{1b}[<35;3;4M\u{1b}[<35;6;4M")
    }

    @Test func copyIsOnlyForASelection() {
        let view = view(lines: 3)
        let copy = NSMenuItem(title: "Copy", action: #selector(TerminalView.copy(_:)), keyEquivalent: "c")
        #expect(!view.validateMenuItem(copy))
        view.selectAll(nil)
        #expect(view.validateMenuItem(copy))
        #expect(view.terminal.selectedText == "line 1 سلام\nline 2 سلام\nline 3 سلام")
    }
}
