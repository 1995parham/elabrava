import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The view redraws only the rows that output changed: the picture after a
/// redraw of those rows must be the picture of a full redraw.
@MainActor @Suite struct TerminalViewRedrawTests {
    init() { TerminalFonts.register() }

    private func view() -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 10 * view.cell.height + 2 * padding))
        return view
    }

    private func full(_ view: TerminalView) -> NSBitmapImageRep {
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Draws only `rect` of `view` and puts its pixels at their place in
    /// `picture`, as a partial redraw updates the window: `cacheDisplay`
    /// puts a rectangle at the bitmap's corner.
    private func paint(_ view: TerminalView, _ rect: CGRect, onto picture: NSBitmapImageRep) {
        let part = view.bitmapImageRepForCachingDisplay(in: rect)!
        view.cacheDisplay(in: rect, to: part)
        let scale = CGFloat(picture.pixelsWide) / view.bounds.width
        let left = Int((rect.minX * scale).rounded()), top = Int((rect.minY * scale).rounded())
        for y in 0..<part.pixelsHigh where top + y < picture.pixelsHigh {
            for x in 0..<part.pixelsWide where left + x < picture.pixelsWide {
                picture.setColor(part.colorAt(x: x, y: y)!, atX: left + x, y: top + y)
            }
        }
    }

    /// Draws `view`, writes `change`, draws only what `redrawRects` names
    /// onto the same picture, and compares it with a full drawing.
    private func check(_ before: String, then change: String, expectRows: Bool = true) throws {
        let view = view()
        view.terminal.write(before)
        let picture = full(view)
        view.terminal.write(change)
        let rects = view.redrawRects(view.terminal.changedRows())
        if expectRows { #expect(rects != nil, "a change of some rows redraws all") }
        for rect in rects ?? [view.bounds] { paint(view, rect, onto: picture) }
        let fresh = full(view)
        #expect(picture.pixelsWide == fresh.pixelsWide)
        var differ = 0
        for y in 0..<fresh.pixelsHigh {
            for x in 0..<fresh.pixelsWide where picture.colorAt(x: x, y: y) != fresh.colorAt(x: x, y: y) {
                differ += 1
            }
        }
        #expect(differ == 0, "\(differ) pixels differ from a full drawing")
    }

    @Test func typingOnOneRowMatchesAFullDrawing() throws {
        try check("one\r\ntwo\r\n$ ", then: "ls -la")
    }

    @Test func theCursorsOldAndNewRowsAreDrawn() throws {
        try check("one\r\ntwo\r\nthree\r\n$ ", then: "\u{1b}[2;3Hx\u{1b}[8;1H")
    }

    @Test func persianTextAndColoursMatchAFullDrawing() throws {
        try check("سلام دنیا\r\n\u{1b}[1;31mred\u{1b}[0m\r\n", then: "\u{1b}[1;1Hدرود \u{1b}[32mgreen\u{1b}[0m")
    }

    @Test func aScrollRedrawsEverything() throws {
        try check((1...9).map { "line \($0)" }.joined(separator: "\r\n"), then: "\r\nmore\r\nand more", expectRows: false)
    }
}

/// Synchronized output: a program's render hold keeps the view from drawing.
@MainActor @Suite struct TerminalViewHoldTests {
    @Test func aHoldStopsRedrawsUntilItEnds() async throws {
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        view.terminal.write("\u{1b}[?2026h")
        #expect(view.holdsDrawing)
        view.terminal.write("half a frame\u{1b}[?2026l")
        #expect(!view.holdsDrawing)
        #expect(view.holdTimer == nil)
    }

    @Test func aDrawingDuringAHoldShowsTheLastWholeFrame() {
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        view.terminal.write("the whole frame")
        let picture = { () -> Data? in
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.tiffRepresentation
        }
        let before = picture()
        // A blink or an expose in the middle of the update draws nothing new.
        view.terminal.write("\u{1b}[?2026h\r\nhalf of the next")
        #expect(picture() == before)
        view.terminal.write("\u{1b}[?2026l")
        #expect(picture() != before)
    }

    @Test func aHoldThatLastsMoreThanASecondIsNotObeyed() async throws {
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        view.terminal.write("\u{1b}[?2026h")
        #expect(view.holdsDrawing)
        // The timer is on the main run loop, which a busy CI runner served
        // late (2026-12-04): wait up to 5 s, but not less than the second.
        let start = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(900))
        #expect(view.holdsDrawing)
        while view.holdsDrawing, ContinuousClock.now - start < .seconds(5) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!view.holdsDrawing)
        #expect(view.terminal.isHeld)
    }
}
