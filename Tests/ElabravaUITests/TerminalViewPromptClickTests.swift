import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A click on the prompt's input sends the arrows that move the shell's
/// cursor there, with events made in the test: no window, no shell.
@MainActor @Suite struct TerminalViewPromptClickTests {
    init() { TerminalFonts.register() }

    /// What the view sends to the program.
    final class Typed {
        var text = ""
    }

    /// A view of 30 by 4 cells at a prompt "$ " with `input` typed, drawn
    /// once, as the person sees it before a click.
    private func view(input: String, settings: Settings = .standard) -> (TerminalView, Typed) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 30 * view.cell.width + 2 * padding, height: 4 * view.cell.height + 2 * padding))
        view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}\(input)")
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let typed = Typed()
        view.typedOutput = { typed.text += String(decoding: $0, as: UTF8.self) }
        return (view, typed)
    }

    private func mouse(
        _ type: NSEvent.EventType, _ view: TerminalView, column: Double, row: Double = 0.5, clicks: Int = 1,
        time: TimeInterval = 1, flags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        let padding = CGFloat(view.settings.padding)
        let x = padding + CGFloat(column) * view.cell.width
        let y = padding + CGFloat(row) * view.cell.height
        return NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: flags, timestamp: time,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func click(
        _ view: TerminalView, column: Double, row: Double = 0.5, clicks: Int = 1, time: TimeInterval = 1,
        flags: NSEvent.ModifierFlags = []
    ) {
        view.mouseDown(with: mouse(.leftMouseDown, view, column: column, row: row, clicks: clicks, time: time, flags: flags))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: column, row: row, clicks: clicks, time: time, flags: flags))
    }

    private static let left = "\u{1b}[D"
    private static let right = "\u{1b}[C"

    @Test func aClickOnTheInputSendsTheArrowsToThere() {
        let (view, typed) = view(input: "git status")
        // The input starts in column 2 and the cursor is in column 12.
        click(view, column: 6.5)
        #expect(typed.text == String(repeating: Self.left, count: 6))
        // The shell moved its cursor to column 4.
        view.terminal.write("\u{1b}[5G")
        typed.text = ""
        click(view, column: 10.5, time: 5)
        #expect(typed.text == String(repeating: Self.right, count: 6))
        // Past the end goes to the end, column 12; on the prompt nothing.
        view.terminal.write("\u{1b}[11G")
        typed.text = ""
        click(view, column: 25.5, time: 9)
        #expect(typed.text == Self.right + Self.right)
        typed.text = ""
        click(view, column: 0.5, time: 13)
        #expect(typed.text.isEmpty)
        // Application cursor mode.
        view.terminal.write("\u{1b}[?1h")
        click(view, column: 2.5, time: 17)
        #expect(typed.text == String(repeating: "\u{1b}OD", count: 8))
    }

    @Test func aClickOnAPersianLetterGoesToThatLetter() {
        // "سلام" in columns 2 to 5; the view draws س on the right.
        let (view, typed) = view(input: "سلام")
        click(view, column: 5.5)
        #expect(typed.text == String(repeating: Self.left, count: 4))
        // The cursor is now on س; a click on م, drawn in column 2.
        view.terminal.write("\u{1b}[3G")
        typed.text = ""
        click(view, column: 2.5, time: 5)
        #expect(typed.text == String(repeating: Self.right, count: 3))
    }

    @Test func aDragAModifierADoubleClickOrTheSettingOffSendNothing() {
        let (view, typed) = view(input: "make test")
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 3.5))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 7.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 7.5))
        #expect(view.terminal.selectedText?.isEmpty == false)
        #expect(typed.text.isEmpty)
        click(view, column: 4.5, time: 5, flags: .shift)
        click(view, column: 4.5, time: 9, flags: .option)
        click(view, column: 4.5, time: 13, flags: .command)
        #expect(typed.text.isEmpty)
        // A double click selects the word; its second click sends nothing.
        click(view, column: 4.5, time: 20)
        typed.text = ""
        click(view, column: 4.5, clicks: 2, time: 20.1)
        #expect(view.terminal.selectedText == "make")
        #expect(typed.text.isEmpty)
        var off = Settings.standard
        off.clickMovesCursor = false
        let (quiet, quietTyped) = self.view(input: "make test", settings: off)
        click(quiet, column: 4.5)
        #expect(quietTyped.text.isEmpty)
    }

    @Test func aRunningCommandMouseTrackingAndTheAlternateScreenSendNothing() {
        let (running, runningTyped) = view(input: "sleep 9\r\n\u{1b}]133;C;cmdline_url=sleep%209\u{07}")
        click(running, column: 4.5)
        #expect(runningTyped.text.isEmpty)
        // A program that takes the mouse gets the click as its report.
        let (tracking, trackingTyped) = view(input: "ls")
        var reports = Data()
        tracking.pointer.output = { reports.append($0) }
        tracking.terminal.write("\u{1b}[?1000h")
        click(tracking, column: 2.5)
        #expect(trackingTyped.text.isEmpty)
        #expect(!reports.isEmpty)
        let (alternate, alternateTyped) = view(input: "vi")
        alternate.terminal.write("\u{1b}[?1049h")
        click(alternate, column: 2.5)
        #expect(alternateTyped.text.isEmpty)
    }
}
