import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A finger on a touch screen, through the handlers the gesture recognizers
/// call: this Mac has no touch screen, and a recognizer's state is set only
/// by AppKit.
@MainActor @Suite struct TerminalViewTouchTests {
    init() { TerminalFonts.register() }

    /// A view of 40 by 5 cells with `lines` numbered lines written to it.
    private func view(lines: Int) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 5 * view.cell.height + 2 * padding))
        view.terminal.write((1...lines).map { "line \($0) سلام" }.joined(separator: "\r\n"))
        return view
    }

    /// The middle of a cell, in the view's flipped space.
    private func point(_ view: TerminalView, column: Double, row: Double) -> NSPoint {
        let padding = CGFloat(Settings.standard.padding)
        return NSPoint(x: padding + CGFloat(column) * view.cell.width, y: padding + CGFloat(row) * view.cell.height)
    }

    @Test func theRecognizersTakeOnlyDirectTouches() throws {
        let view = view(lines: 1)
        let recognizers = view.gestureRecognizers
        #expect(recognizers.count == 4)
        for recognizer in recognizers {
            #expect(recognizer.allowedTouchTypes == .direct)
            #expect(recognizer.delegate === view)
            #expect(recognizer.delaysPrimaryMouseButtonEvents)
        }
        #expect(recognizers.compactMap { $0 as? NSPanGestureRecognizer }.map(\.buttonMask) == [0])
        #expect(recognizers.compactMap { $0 as? NSPressGestureRecognizer }.map(\.buttonMask) == [0])
        #expect(recognizers.compactMap { $0 as? NSClickGestureRecognizer }.map(\.buttonMask) == [0, 0])
        // A tap waits for the double tap, not the other way.
        let tap = try #require(view.touch.tap)
        let doubleTap = try #require(view.touch.doubleTap)
        #expect(view.gestureRecognizer(tap, shouldRequireFailureOf: doubleTap))
        #expect(!view.gestureRecognizer(doubleTap, shouldRequireFailureOf: tap))
    }

    @Test func theMouseAndTheTrackpadStayOutOfTheRecognizers() {
        let view = view(lines: 1)
        let recognizer = view.gestureRecognizers[0]
        let mouse = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
        #expect(!view.gestureRecognizer(recognizer, shouldAttemptToRecognizeWith: mouse))
        let wheel = NSEvent(
            cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0)!)!
        #expect(!view.gestureRecognizer(recognizer, shouldAttemptToRecognizeWith: wheel))
        // A mouse event that AppKit made from a finger may start a gesture.
        let cg = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
        cg.setIntegerValueField(.mouseEventSubtype, value: Int64(NSEvent.EventSubtype.touch.rawValue))
        #expect(view.gestureRecognizer(recognizer, shouldAttemptToRecognizeWith: NSEvent(cgEvent: cg)!))
    }

    @Test func aDragScrollsTheHistoryWithTheFinger() {
        let view = view(lines: 20)
        #expect(view.terminal.screen().lines.first == "line 16 سلام")
        let at = point(view, column: 5, row: 2)
        let row = view.cell.height
        // Down three rows: the older rows come into view.
        view.touchScrolled(began: true, down: row * 0.5, at: at)
        view.touchScrolled(began: false, down: row * 3, at: at)
        #expect(view.terminal.screen().lines.first == "line 13 سلام")
        // Back up one.
        view.touchScrolled(began: false, down: row * 2, at: at)
        #expect(view.terminal.screen().lines.first == "line 14 سلام")
    }

    @Test func aDragGoesWhereTheWheelGoes() {
        let view = view(lines: 3)
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        // A program with the mouse gets wheel buttons.
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        view.touchScrolled(began: true, down: view.cell.height, at: point(view, column: 2.5, row: 1.5))
        #expect(sent == "\u{1b}[<64;3;2M")
        // The alternate screen without the mouse: the arrow keys.
        sent = ""
        view.terminal.write("\u{1b}[?1000l\u{1b}[?1049h")
        view.touchScrolled(began: true, down: -2 * view.cell.height, at: point(view, column: 2.5, row: 1.5))
        #expect(sent == "\u{1b}[B\u{1b}[B")
    }

    @Test func aTapSendsAClickOnlyToAProgramThatAskedForTheMouse() {
        let view = view(lines: 3)
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        view.touched(.tap, at: point(view, column: 2.5, row: 1.5))
        #expect(sent.isEmpty)
        #expect(view.terminal.selectedText == nil)
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        view.touched(.tap, at: point(view, column: 2.5, row: 1.5))
        #expect(sent == "\u{1b}[<0;3;2M\u{1b}[<0;3;2m")
    }

    @Test func aTapGivesTheViewTheKeys() {
        let view = view(lines: 1)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = view
        window.makeFirstResponder(nil)
        view.touched(.tap, at: point(view, column: 1, row: 0.5))
        #expect(window.firstResponder === view)
    }

    @Test func aDoubleTapSelectsAWordAndALongPressADrag() {
        let view = view(lines: 3)
        view.touched(.doubleTap, at: point(view, column: 8.5, row: 2.5))
        #expect(view.terminal.selectedText == "سلام")
        // Also when the program has the mouse: a finger has no Option key.
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        view.touched(.pressBegan, at: point(view, column: 0.2, row: 0.5))
        view.touched(.pressMoved, at: point(view, column: 11.8, row: 1.5))
        view.touched(.pressEnded, at: point(view, column: 11.8, row: 1.5))
        #expect(view.terminal.selectedText == "line 1 سلام\nline 2 سلام")
        #expect(sent.isEmpty)
    }

    @Test func theFindBarAndThePaletteKeepTheirTouches() {
        let view = view(lines: 1)
        let bar = NSView(frame: NSRect(x: 100, y: 0, width: 80, height: 30))
        view.addSubview(bar)
        #expect(!view.ownsTouch(at: NSPoint(x: 120, y: 10)))
        #expect(view.ownsTouch(at: NSPoint(x: 20, y: 10)))
        bar.isHidden = true
        #expect(view.ownsTouch(at: NSPoint(x: 120, y: 10)))
    }
}
