import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// ⌘ over a link and ⌘-click, with events made in the test: no window, no
/// shell, and an opener that only records, so no browser opens.
@MainActor @Suite struct TerminalViewLinksTests {
    init() { TerminalFonts.register() }

    @MainActor final class Recorder: LinkOpening {
        var opened: [Links.Target] = []
        func open(_ target: Links.Target) { opened.append(target) }
    }

    /// A view of 40 by 3 cells with `text` written to it, and its recorder.
    private func view(_ text: String, settings: Settings = .standard) -> (TerminalView, Recorder) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 3 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let recorder = Recorder()
        view.links.opener = recorder
        return (view, recorder)
    }

    /// An event at a place on the grid. Without a window, a location is in
    /// the view's own space, which is flipped, so y counts from the bottom.
    private func mouse(
        _ type: NSEvent.EventType, _ view: TerminalView, column: Double, row: Double, flags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        let padding = CGFloat(view.settings.padding)
        let x = padding + CGFloat(column) * view.cell.width
        let y = padding + CGFloat(row) * view.cell.height
        return NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: flags, timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// ⌘ alone going down or up.
    private func command(down: Bool) -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: down ? .command : [], timestamp: 1, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_Command))!
    }

    private let osc8 = "see \u{1b}]8;;https://example.com/real\u{1b}\\the docs\u{1b}]8;;\u{1b}\\ or https://example.com/b."

    @Test func commandOverALinkUnderlinesItAndShowsAHiddenTarget() {
        let (view, _) = view(osc8)
        // No ⌘: nothing.
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 5.5, row: 0.5))
        #expect(view.links.hovered == nil)
        // ⌘ goes down with the pointer still on "the docs".
        view.flagsChanged(with: command(down: true))
        #expect(view.links.hovered?.url == "https://example.com/real")
        #expect(view.toolTip == "https://example.com/real")
        // The plain URL shows its own target: no tooltip.
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 18.5, row: 0.5, flags: .command))
        #expect(view.links.hovered?.url == "https://example.com/b")
        #expect(view.toolTip == nil)
        // Off the link, and ⌘ up.
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 1.5, row: 0.5, flags: .command))
        #expect(view.links.hovered == nil)
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 18.5, row: 0.5, flags: .command))
        view.flagsChanged(with: command(down: false))
        #expect(view.links.hovered == nil)
    }

    @Test func theUnderlineIsDrawnUnderTheLinkOnly() throws {
        let (view, _) = view(osc8)
        func bitmap() -> NSBitmapImageRep {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }
        let before = bitmap()
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 5.5, row: 0.5, flags: .command))
        let after = bitmap()
        // The pixels that changed, in points from the grid's top left.
        let scale = Double(after.pixelsWide) / Double(view.bounds.width)
        let padding = Double(view.settings.padding)
        var xs: [Double] = []
        var ys: [Double] = []
        for x in 0..<after.pixelsWide {
            for y in 0..<after.pixelsHigh where after.colorAt(x: x, y: y) != before.colorAt(x: x, y: y) {
                xs.append(Double(x) / scale - padding)
                ys.append(Double(y) / scale - padding)
            }
        }
        let width = Double(view.cell.width)
        let height = Double(view.cell.height)
        try #require(!xs.isEmpty, "the underline is drawn")
        // "the docs" is columns 4 to 11 of row 0, and the line is in its lower half.
        #expect(xs.min()! >= 4 * width - 0.5 && xs.max()! <= 12 * width + 0.5, "\(xs.min()!)...\(xs.max()!)")
        #expect(ys.min()! >= height / 2 && ys.max()! <= height + 0.5, "\(ys.min()!)...\(ys.max()!)")
    }

    @Test func commandClickOpensTheLinkAndSelectsNothing() {
        let (view, recorder) = view(osc8)
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 6.5, row: 0.5, flags: .command))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 20.5, row: 0.5, flags: .command))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 20.5, row: 0.5, flags: .command))
        #expect(recorder.opened == [.open(URL(string: "https://example.com/real")!)])
        #expect(view.terminal.selectedText == nil)
        // The trailing dot is not part of the plain URL.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 34.5, row: 0.5, flags: .command))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 34.5, row: 0.5, flags: .command))
        #expect(recorder.opened.last == .open(URL(string: "https://example.com/b")!))
        // A click without ⌘ selects, as before, and opens nothing.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 4.2, row: 0.5))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 6.8, row: 0.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 6.8, row: 0.5))
        #expect(recorder.opened.count == 2)
        #expect(view.terminal.selectedText == "the")
    }

    @Test func aProgramWithTheMouseStillLetsCommandClickOpen() {
        let (view, recorder) = view("https://example.com/x")
        var sent = Data()
        view.pointer.output = { sent += $0 }
        view.terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 3.5, row: 0.5, flags: .command))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 3.5, row: 0.5, flags: .command))
        #expect(recorder.opened.count == 1)
        #expect(sent.isEmpty)
    }

    @Test func otherSchemesAndRemoteFilesDoNothing() {
        let (view, recorder) = view(
            "\u{1b}]8;;ssh://host\u{1b}\\host\u{1b}]8;;\u{1b}\\ \u{1b}]8;;file://server/x\u{1b}\\far\u{1b}]8;;\u{1b}\\ file:///tmp/near"
        )
        for column in [1.5, 6.5] {
            view.mouseMoved(with: mouse(.mouseMoved, view, column: column, row: 0.5, flags: .command))
            #expect(view.links.hovered == nil)
            view.mouseDown(with: mouse(.leftMouseDown, view, column: column, row: 0.5, flags: .command))
            view.mouseUp(with: mouse(.leftMouseUp, view, column: column, row: 0.5, flags: .command))
        }
        #expect(recorder.opened.isEmpty)
        // A local file shows in the Finder.
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 12.5, row: 0.5, flags: .command))
        #expect(recorder.opened == [.reveal(URL(filePath: "/tmp/near"))])
    }

    @Test func linksOffInTheConfigDoNothing() {
        let settings = Settings(config: ConfigFile(text: "[links]\nenabled = false\n"))
        let (view, recorder) = view("https://example.com/x", settings: settings)
        view.mouseMoved(with: mouse(.mouseMoved, view, column: 3.5, row: 0.5, flags: .command))
        #expect(view.links.hovered == nil)
        view.mouseDown(with: mouse(.leftMouseDown, view, column: 3.5, row: 0.5, flags: .command))
        view.mouseUp(with: mouse(.leftMouseUp, view, column: 3.5, row: 0.5, flags: .command))
        #expect(recorder.opened.isEmpty)
    }
}
