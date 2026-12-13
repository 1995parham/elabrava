import Foundation
import Testing

@testable import ElabravaCore

/// The scroll indicator's rules (`docs/specs/scroll-indicator.md`): when it
/// shows, where its knob is, and where a drag or a click on it goes.
@Suite struct ScrollIndicatorTests {
    /// 100 rows of history over a screen of 20.
    private let bottom = Scrollbar(total: 120, offset: 100, length: 20)

    @Test func theKnobIsTheViewportsShareAndPlace() throws {
        // 20 of 120 rows in a track of 600 points: 100 points, at the bottom.
        #expect(ScrollIndicator.knob(bottom, track: 600) == Knob(top: 500, height: 100))
        // At the top of the history, and half way.
        #expect(ScrollIndicator.knob(Scrollbar(total: 120, offset: 0, length: 20), track: 600) == Knob(top: 0, height: 100))
        #expect(ScrollIndicator.knob(Scrollbar(total: 120, offset: 50, length: 20), track: 600) == Knob(top: 250, height: 100))
        // No history: no knob.
        #expect(ScrollIndicator.knob(Scrollbar(total: 20, offset: 0, length: 20), track: 600) == nil)
        #expect(ScrollIndicator.knob(Scrollbar(total: 0, offset: 0, length: 0), track: 600) == nil)
    }

    @Test func aLongHistoryKeepsTheKnobVisible() throws {
        // 24 rows of 100,024: the share is a fraction of a point.
        let long = Scrollbar(total: 100_024, offset: 50_000, length: 24)
        let knob = try #require(ScrollIndicator.knob(long, track: 600))
        #expect(knob.height == ScrollIndicator.minimumKnob)
        #expect(abs(knob.top - (600 - ScrollIndicator.minimumKnob) * 0.5) < 0.001)
        // A track shorter than the least knob: the knob fills it.
        #expect(ScrollIndicator.knob(long, track: 10) == Knob(top: 0, height: 10))
        // An offset past the history (it never comes from the library) stays in the track.
        #expect(ScrollIndicator.knob(Scrollbar(total: 120, offset: 500, length: 20), track: 600) == Knob(top: 500, height: 100))
    }

    @Test func aDragMapsTheKnobsTopToARow() {
        // The knob moves in 500 points for 100 rows: 5 points a row.
        #expect(ScrollIndicator.row(knobTop: 0, bar: bottom, track: 600) == 0)
        #expect(ScrollIndicator.row(knobTop: 250, bar: bottom, track: 600) == 50)
        #expect(ScrollIndicator.row(knobTop: 252, bar: bottom, track: 600) == 50)
        #expect(ScrollIndicator.row(knobTop: 253, bar: bottom, track: 600) == 51)
        #expect(ScrollIndicator.row(knobTop: 500, bar: bottom, track: 600) == 100)
        // Past either end it stops there.
        #expect(ScrollIndicator.row(knobTop: -40, bar: bottom, track: 600) == 0)
        #expect(ScrollIndicator.row(knobTop: 900, bar: bottom, track: 600) == 100)
        // A knob that fills the track does not move the viewport.
        let short = Scrollbar(total: 30, offset: 7, length: 24)
        #expect(ScrollIndicator.row(knobTop: 3, bar: short, track: 10) == 7)
        // Each place of the knob maps back to the row it shows.
        for offset in [0, 1, 37, 99, 100] {
            let bar = Scrollbar(total: 120, offset: offset, length: 20)
            let knob = ScrollIndicator.knob(bar, track: 600)!
            #expect(ScrollIndicator.row(knobTop: knob.top, bar: bar, track: 600) == offset)
        }
    }

    @Test func aClickOnTheTrackPagesTowardIt() {
        let knob = Knob(top: 200, height: 100)
        #expect(ScrollIndicator.pages(at: 50, knob: knob) == -1)
        #expect(ScrollIndicator.pages(at: 250, knob: knob) == 0)
        #expect(ScrollIndicator.pages(at: 200, knob: knob) == 0)
        #expect(ScrollIndicator.pages(at: 300, knob: knob) == 0)
        #expect(ScrollIndicator.pages(at: 301, knob: knob) == 1)
    }

    @Test func autoShowsAfterAScrollAndFadesASecondLater() {
        var indicator = ScrollIndicator()
        let first = indicator.follow(bottom, now: 0)
        #expect(first)
        // The first look is no scroll.
        #expect(!indicator.shows(at: 0))
        // The same bar again changes nothing.
        let again = indicator.follow(bottom, now: 0.1)
        #expect(!again)
        // A scroll back: shown while the viewport is not at the bottom.
        indicator.follow(Scrollbar(total: 120, offset: 90, length: 20), now: 1)
        #expect(indicator.shows(at: 1))
        #expect(indicator.shows(at: 60))
        #expect(indicator.hidesAt(after: 60) == nil)
        // Back at the bottom: a second more, then it fades.
        indicator.follow(bottom, now: 70)
        #expect(indicator.shows(at: 70.5))
        #expect(indicator.hidesAt(after: 70.5) == 71)
        #expect(!indicator.shows(at: 71))
        #expect(indicator.hidesAt(after: 71) == nil)
    }

    @Test func outputIsNoScroll() {
        var indicator = ScrollIndicator()
        indicator.follow(bottom, now: 0)
        // Output at the bottom: the viewport follows it, and the history grows.
        indicator.follow(Scrollbar(total: 121, offset: 101, length: 20), now: 1)
        #expect(!indicator.shows(at: 1))
        // Output that the app wrote: the knob moves, the bar does not show.
        indicator.follow(Scrollbar(total: 121, offset: 90, length: 20), now: 2, output: true)
        // It shows because the viewport is not at the bottom, not for the move.
        #expect(indicator.shows(at: 2))
        #expect(indicator.shownUntil < 2)
    }

    @Test func thePointerNearTheEdgeShowsItAndItsLeaveFades() {
        var indicator = ScrollIndicator()
        indicator.follow(bottom, now: 0)
        #expect(ScrollIndicator.isNearEdge(x: 790, width: 800))
        #expect(ScrollIndicator.isNearEdge(x: 784, width: 800))
        #expect(!ScrollIndicator.isNearEdge(x: 783, width: 800))
        #expect(!ScrollIndicator.isNearEdge(x: 801, width: 800))
        let near = indicator.pointer(near: true, now: 5)
        let stillNear = indicator.pointer(near: true, now: 5.5)
        #expect(near && !stillNear)
        #expect(indicator.shows(at: 30))
        let left = indicator.pointer(near: false, now: 30)
        #expect(left)
        #expect(indicator.shows(at: 30.9))
        #expect(!indicator.shows(at: 31))
        // A drag keeps it, and its end gives a second more.
        indicator.drag(true, now: 40)
        #expect(indicator.shows(at: 50))
        indicator.drag(false, now: 50)
        #expect(indicator.hidesAt(after: 50) == 51)
    }

    @Test func alwaysAndNeverAndTheAlternateScreen() {
        var always = ScrollIndicator(mode: .always)
        always.follow(bottom, now: 0)
        #expect(always.shows(at: 0))
        #expect(always.hidesAt(after: 0) == nil)
        var never = ScrollIndicator(mode: .never)
        never.follow(bottom, now: 0)
        never.follow(Scrollbar(total: 120, offset: 0, length: 20), now: 1)
        never.pointer(near: true, now: 1)
        #expect(!never.shows(at: 1))
        // No history, or the alternate screen (nil): nothing in any mode.
        for mode in [ScrollbarMode.auto, .always] {
            var indicator = ScrollIndicator(mode: mode)
            indicator.follow(Scrollbar(total: 20, offset: 0, length: 20), now: 0)
            indicator.pointer(near: true, now: 0)
            #expect(!indicator.shows(at: 0))
            indicator.follow(bottom, now: 1)
            indicator.follow(Scrollbar(total: 120, offset: 50, length: 20), now: 2)
            indicator.follow(nil, now: 3)
            #expect(!indicator.shows(at: 3))
        }
    }

    @Test func theTerminalGivesTheBarAndScrollsToARow() throws {
        let terminal = Terminal(columns: 20, rows: 5, settings: .standard)
        terminal.write((1...30).map { "line \($0)" }.joined(separator: "\r\n"))
        let bar = try #require(terminal.scrollbar)
        #expect(bar.length == 5)
        #expect(bar.total == 30)
        #expect(bar.isAtBottom)
        terminal.scroll(toRow: 3)
        #expect(terminal.scrollbar?.offset == 3)
        #expect(terminal.screen().lines.first == "line 4")
        // Past the bottom it stops at the bottom.
        terminal.scroll(toRow: 1000)
        #expect(terminal.isAtBottom)
        // The alternate screen has none.
        terminal.write("\u{1b}[?1049h")
        #expect(terminal.scrollbar == nil)
    }
}
