import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The progress strip, the title and the bell's mark, with the reports
/// written to the terminal: no window, no shell, no sound.
@MainActor @Suite struct TerminalViewProgressTests {
    init() { TerminalFonts.register() }

    /// A view with no sound for the bell, and the titles it gives.
    private func view() -> (TerminalView, () -> [String]) {
        var settings = Settings.standard
        settings.bell.sound = false
        let view = TerminalView(settings: settings, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        var titles: [String] = []
        view.onTitle = { titles.append($0) }
        return (view, { titles })
    }

    @Test func aReportShowsTheStripAndTheTitle() throws {
        let (view, titles) = view()
        var changes = 0
        view.status.onChange = { changes += 1 }
        view.terminal.write("\u{1b}]2;make\u{07}\u{1b}]9;4;1;42\u{07}")
        #expect(titles().last == "42% make")
        #expect(view.status.progress.report == ProgressReport(.set, percent: 42))
        let strip = try #require(view.status.strip)
        #expect(!strip.isHidden)
        #expect(strip.frame == NSRect(x: 0, y: 0, width: 400, height: ProgressStrip.height))
        #expect(strip.hitTest(NSPoint(x: 10, y: 1)) == nil)
        view.terminal.write("\u{1b}]9;4;2\u{07}")
        #expect(titles().last == "⚠ make")
        #expect(strip.color == .systemRed)
        // The same report again changes nothing.
        view.terminal.write("\u{1b}]9;4;2\u{07}")
        #expect(changes == 2)
        // With no window the piece of an indeterminate bar does not move.
        view.terminal.write("\u{1b}]9;4;3\u{07}")
        #expect(!strip.moves)
        view.terminal.write("\u{1b}]9;4;0\u{07}")
        #expect(strip.isHidden)
        #expect(titles().last == "make")
    }

    @Test func theCommandsEndAndTheTimeoutClearTheProgress() {
        let (view, titles) = view()
        view.terminal.write("\u{1b}]133;C\u{07}\u{1b}]9;4;1;5\u{07}")
        #expect(view.status.progress.report != nil)
        view.terminal.write("\u{1b}]133;D;0\u{07}")
        #expect(view.status.progress.report == nil)
        #expect(view.status.strip?.isHidden == true)
        view.terminal.write("\u{1b}]9;4;4\u{07}")
        #expect(titles().last == "⏸ Elabrava")
        view.expireProgress(at: ProcessInfo.processInfo.systemUptime + 1)
        #expect(view.status.progress.report != nil)
        view.expireProgress(at: ProcessInfo.processInfo.systemUptime + ProgressWatch.timeout)
        #expect(view.status.progress.report == nil)
        #expect(titles().last == "Elabrava")
    }

    @Test func aBellBehindMarksTheTitleUntilTheTabIsShown() {
        _ = NSApplication.shared
        let (view, titles) = view()
        // A view with no window is not in front.
        view.terminal.write("\u{07}")
        #expect(view.status.bell.marked)
        #expect(titles().last == "🔔 Elabrava")
        view.tabShown()
        #expect(!view.status.bell.marked)
        #expect(titles().last == "Elabrava")
        // `[bell] attention = false` leaves the title alone.
        view.settings.bell.attention = false
        view.terminal.write("\u{07}")
        #expect(!view.status.bell.marked)
    }

    @Test func theFlashIsAWashOrAFrame() throws {
        for framed in [false, true] {
            let flash = BellFlash(frame: NSRect(x: 0, y: 0, width: 20, height: 20), color: .white, framed: framed)
            let picture = try #require(flash.bitmapImageRepForCachingDisplay(in: flash.bounds))
            flash.cacheDisplay(in: flash.bounds, to: picture)
            // The middle is washed only without Reduce Motion; the edge always.
            let middle = try #require(picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh / 2))
            let edge = try #require(picture.colorAt(x: 0, y: picture.pixelsHigh / 2))
            #expect((middle.alphaComponent > 0) == !framed)
            #expect(edge.alphaComponent > 0)
            #expect(flash.hitTest(NSPoint(x: 5, y: 5)) == nil)
        }
    }

    @Test func aClosedTabStopsItsWaitsAndTheAutoscroll() {
        let (view, _) = view()
        let center = NotificationCenter.default
        let name = Notification.Name("ElabravaTestNotification")
        view.status.shownObserver = center.addObserver(forName: name, object: nil, queue: nil) { _ in }
        view.status.agentShownObserver = center.addObserver(forName: name, object: nil, queue: nil) { _ in }
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in }
        view.pointer.autoscroll = timer
        view.hangUp()
        #expect(view.status.shownObserver == nil)
        #expect(view.status.agentShownObserver == nil)
        #expect(view.pointer.autoscroll == nil)
        #expect(!timer.isValid)
    }
}
