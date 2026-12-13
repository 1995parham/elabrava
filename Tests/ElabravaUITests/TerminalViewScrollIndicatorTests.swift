import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The scroll indicator at the right edge (`[window] scrollbar`), with
/// events made in the test and a clock of its own: no window in front, no
/// shell, no real pointer.
@MainActor @Suite struct TerminalViewScrollIndicatorTests {
    init() { TerminalFonts.register() }

    /// The test's time, in seconds.
    final class Clock {
        var now = 100.0
    }

    /// A view of 40 by 5 cells with `lines` numbered lines written to it.
    private func view(lines: Int, config: String = "", clock: Clock = Clock()) -> TerminalView {
        let view = TerminalView(settings: Settings(config: ConfigFile(text: config)), environment: [:])
        view.scrolling.clock = { clock.now }
        let padding = CGFloat(view.settings.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 5 * view.cell.height + 2 * padding))
        view.terminal.write((1...lines).map { "line \($0)" }.joined(separator: "\r\n"))
        view.followScroll()
        return view
    }

    private func indicator(_ view: TerminalView) throws -> ScrollIndicatorView {
        try #require(view.scrolling.view)
    }

    /// An event at `y` points down the indicator's track. Without a window,
    /// a location is in the terminal view's space, from the bottom.
    private func mouse(_ type: NSEvent.EventType, _ view: TerminalView, track y: CGFloat) -> NSEvent {
        let x = view.bounds.width - 4
        let place = view.titlebarHeight + ScrollIndicatorView.inset + y
        return NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: view.bounds.height - place), modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func wheel(_ lines: Int32) -> NSEvent {
        NSEvent(
            cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!)!
    }

    @Test func itOverlaysTheRightPaddingAndHidesWithNothingToShow() throws {
        let view = view(lines: 3)
        let bar = try indicator(view)
        // Inside the right padding of 12 points, the full height.
        #expect(bar.frame.minX == view.bounds.width - ScrollIndicatorView.width)
        #expect(bar.frame.minX >= view.gridOrigin.x + 40 * view.cell.width)
        #expect(bar.frame.height == view.bounds.height)
        // No history: hidden, and the wheel does not show it.
        view.scrollWheel(with: wheel(1))
        view.followScroll()
        #expect(bar.isHidden && !bar.shown)
        #expect(bar.hitTest(NSPoint(x: bar.frame.midX, y: bar.frame.midY)) == nil)
    }

    @Test func theWheelShowsItAndItFadesASecondAfterTheBottom() throws {
        let clock = Clock()
        let view = view(lines: 20, clock: clock)
        let bar = try indicator(view)
        // At the bottom after output: nothing shows.
        #expect(!bar.shown)
        #expect(bar.bar == Scrollbar(total: 20, offset: 15, length: 5))
        view.scrollWheel(with: wheel(1))
        view.viewWillDraw()
        #expect(bar.shown && !bar.isHidden)
        #expect(bar.bar?.offset == 12)
        let knob = try #require(bar.knob)
        #expect(abs(knob.top - (bar.track - knob.height) * 12 / 15) < 0.001)
        // It stays while the history shows, however long.
        clock.now += 30
        view.showScrollIndicator()
        #expect(bar.shown)
        // Back to the bottom: one second more.
        view.scrollWheel(with: wheel(-10))
        view.viewWillDraw()
        clock.now += 0.9
        view.showScrollIndicator()
        #expect(bar.shown)
        #expect(view.scrolling.hideTimer != nil)
        clock.now += 0.2
        view.showScrollIndicator()
        #expect(!bar.shown)
        #expect(bar.isHidden)
    }

    @Test func outputMovesTheKnobAndDoesNotShowIt() throws {
        let view = view(lines: 20)
        let bar = try indicator(view)
        view.output(Data("\r\nmore\r\nand more".utf8))
        #expect(!bar.shown)
        #expect(bar.bar == Scrollbar(total: 22, offset: 17, length: 5))
        // Scrolled back, output keeps the viewport and shrinks the knob.
        view.scrollWheel(with: wheel(1))
        view.output(Data("\r\nyet more".utf8))
        #expect(bar.shown)
        #expect(bar.bar == Scrollbar(total: 23, offset: 14, length: 5))
    }

    @Test func keysFindAndPromptsMoveTheKnob() throws {
        let view = view(lines: 30)
        let bar = try indicator(view)
        let pageUp = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.shift, .function], timestamp: 1, windowNumber: 0, context: nil,
            characters: "\u{F72C}", charactersIgnoringModifiers: "\u{F72C}", isARepeat: false, keyCode: UInt16(kVK_PageUp))!
        #expect(view.scrollKey(pageUp))
        view.viewWillDraw()
        #expect(bar.bar?.offset == 20)
        #expect(bar.shown)
        view.showFind("line 4")
        view.viewWillDraw()
        #expect(bar.bar?.offset == view.terminal.scrollbar?.offset)
        #expect(bar.bar?.isAtBottom == false)
    }

    @Test func aDragOfTheKnobScrollsAndReachesNoProgram() throws {
        let clock = Clock()
        let view = view(lines: 40, clock: clock)
        let bar = try indicator(view)
        // A program that asked for every motion and click.
        view.terminal.write("\u{1b}[?1003h\u{1b}[?1006h")
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        // The pointer comes near the edge: the bar shows, and the moves over it go nowhere.
        view.mouseMoved(with: mouse(.mouseMoved, view, track: 10))
        #expect(bar.shown && bar.hovered)
        #expect(sent.isEmpty)
        let knob = try #require(bar.knob)
        // Grab the knob in its middle and drag it to the top of the track.
        let down = mouse(.leftMouseDown, view, track: CGFloat(knob.top + knob.height / 2))
        let target = try #require(view.hitTest(view.convert(down.locationInWindow, from: nil)))
        #expect(target === bar)
        bar.mouseDown(with: down)
        #expect(view.scrolling.indicator.dragging)
        bar.mouseDragged(with: mouse(.leftMouseDragged, view, track: CGFloat(knob.height / 2)))
        #expect(view.terminal.scrollbar?.offset == 0)
        #expect(view.terminal.screen().lines.first == "line 1")
        // Half way down the room the knob moves in: half the history.
        let room = bar.track - knob.height
        bar.mouseDragged(with: mouse(.leftMouseDragged, view, track: CGFloat(room / 2 + knob.height / 2)))
        #expect(view.terminal.scrollbar?.offset == 18)
        bar.mouseUp(with: mouse(.leftMouseUp, view, track: CGFloat(room / 2 + knob.height / 2)))
        #expect(!view.scrolling.indicator.dragging)
        // The program got nothing, and nothing is selected.
        #expect(sent.isEmpty)
        #expect(view.terminal.selectedText == nil)
        // The pointer leaves: a second later it fades (the history still shows, so it stays).
        view.mouseExited(
            with: NSEvent.enterExitEvent(
                with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil)!)
        #expect(bar.shown)
    }

    @Test func aClickOnTheTrackPagesTowardIt() throws {
        let view = view(lines: 40)
        let bar = try indicator(view)
        view.mouseMoved(with: mouse(.mouseMoved, view, track: 10))
        // At the bottom the knob is at the bottom: a click at the top pages up.
        bar.mouseDown(with: mouse(.leftMouseDown, view, track: 1))
        bar.mouseUp(with: mouse(.leftMouseUp, view, track: 1))
        #expect(view.terminal.scrollbar?.offset == 30)
        bar.mouseDown(with: mouse(.leftMouseDown, view, track: 1))
        #expect(view.terminal.scrollbar?.offset == 25)
        // Below the knob: a screen down.
        bar.mouseDown(with: mouse(.leftMouseDown, view, track: CGFloat(bar.track - 1)))
        #expect(view.terminal.scrollbar?.offset == 30)
        #expect(view.terminal.selectedText == nil)
        // A right click stays on the bar too.
        var sent = ""
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        bar.rightMouseDown(with: mouse(.rightMouseDown, view, track: 1))
        #expect(sent.isEmpty)
    }

    @Test func theModesAndTheAlternateScreen() throws {
        let always = view(lines: 20, config: "[window]\nscrollbar = \"always\"\n")
        #expect(try indicator(always).shown)
        let never = view(lines: 20, config: "[window]\nscrollbar = \"never\"\n")
        never.scrollWheel(with: wheel(2))
        never.viewWillDraw()
        never.mouseMoved(with: mouse(.mouseMoved, never, track: 10))
        #expect(try !indicator(never).shown)
        // A reload to "auto" while the history shows: it shows.
        never.apply(Settings(config: ConfigFile(text: "")))
        #expect(try indicator(never).shown)
        // The alternate screen has no history: it hides in every mode.
        always.terminal.write("\u{1b}[?1049h")
        always.viewWillDraw()
        #expect(try !indicator(always).shown)
        always.terminal.write("\u{1b}[?1049l")
        always.viewWillDraw()
        #expect(try indicator(always).shown)
    }

    @Test func itTakesTheThemesForeground() throws {
        let view = view(lines: 20, config: "[window]\nscrollbar = \"always\"\n")
        #expect(try indicator(view).color == view.settings.foreground)
        view.apply(Settings(config: ConfigFile(text: "[window]\nscrollbar = \"always\"\n[theme]\nmode = \"light\"\n")))
        #expect(try indicator(view).color == Theme.day.foreground)
    }

    @Test func theSnapshotShowsTheKnobInThePadding() throws {
        let view = view(lines: 20, config: "[window]\nscrollbar = \"always\"\n")
        let bar = try indicator(view)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let knob = try #require(bar.knob)
        let x = Int(((bar.frame.maxX - ScrollIndicatorView.margin - ScrollIndicatorView.knobWidth / 2) * scale).rounded())
        let y = Int(((bar.frame.minY + ScrollIndicatorView.inset + CGFloat(knob.top + knob.height / 2)) * scale).rounded())
        let pixel = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        let background = NSColor(view.settings.background).usingColorSpace(.sRGB)!
        // Night's light foreground over its dark background: lighter there.
        #expect(pixel.brightnessComponent > background.brightnessComponent + 0.1)
        // Above the knob, the padding keeps the background.
        let above = try #require(rep.colorAt(x: x, y: Int(((bar.frame.minY + 1) * scale).rounded()))?.usingColorSpace(.sRGB))
        #expect(abs(above.brightnessComponent - background.brightnessComponent) < 0.02)
    }

    @Test func aChangeOfTheKnobDoesNotRedrawTheRows() throws {
        let view = view(lines: 20)
        // A window that is never ordered in. An app built with a recent SDK
        // draws every view into a layer of its own; the test process asks for it.
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.wantsLayer = true
        view.scrollWheel(with: wheel(1))
        let bar = try indicator(view)
        func display() {
            window.displayIfNeeded()
            view.layer?.displayIfNeeded()
            bar.layer?.displayIfNeeded()
        }
        display()
        #expect(bar.shown)
        #expect(view.drawnScreen != nil, "the view drew")
        view.drawnScreen = nil
        // The pointer comes near: the knob widens; the terminal's rows are not drawn again.
        view.mouseMoved(with: mouse(.mouseMoved, view, track: 10))
        #expect(bar.hovered)
        #expect(!view.needsDisplay)
        display()
        #expect(view.drawnScreen == nil)
        // A scroll draws both.
        view.scrollWheel(with: wheel(1))
        display()
        #expect(view.drawnScreen != nil)
    }
}
