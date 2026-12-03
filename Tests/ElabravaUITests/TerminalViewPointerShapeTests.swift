import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The pointer's shape and its hiding while typing, with events made in the
/// test: no window, no shell, and a recorder in place of `NSCursor.set` and
/// `setHiddenUntilMouseMoves`, so the person's pointer never changes.
@MainActor @Suite struct TerminalViewPointerShapeTests {
    init() {
        TerminalFonts.register()
        // AppKit has no I-beam before the app object exists.
        _ = NSApplication.shared
    }

    @MainActor final class Recorder {
        var shown: [PointerShape] = []
        var hidden = 0
    }

    /// A view of 40 by 3 cells with `text` written to it, and its recorder;
    /// its window is in front when `inFront`.
    private func view(_ text: String = "", settings: Settings = .standard, inFront: Bool = true) -> (
        TerminalView, Recorder
    ) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 3 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let recorder = Recorder()
        view.pointerShapes.show = { recorder.shown.append($0) }
        view.pointerShapes.hide = { recorder.hidden += 1 }
        view.pointerShapes.inFront = { _ in inFront }
        return (view, recorder)
    }

    private func osc22(_ name: String) -> String { "\u{1b}]22;\(name)\u{1b}\\" }

    /// The pointer coming into the view.
    private func cursorUpdate() -> NSEvent {
        NSEvent.enterExitEvent(
            with: .cursorUpdate, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil)!
    }

    /// The pointer at a cell, with `flags` held.
    private func moved(_ view: TerminalView, column: Double, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let padding = CGFloat(view.settings.padding)
        let x = padding + CGFloat(column) * view.cell.width
        let y = padding + 0.5 * view.cell.height
        return NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: flags, timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }

    private func key(_ characters: String, code: Int, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
    }

    @Test func theIBeamShowsUntilAProgramAsks() {
        let (view, recorder) = view()
        view.cursorUpdate(with: cursorUpdate())
        #expect(recorder.shown == [.text])
    }

    @Test func aProgramsShapeShowsOnceWhenItChanges() {
        let (view, recorder) = view()
        view.cursorUpdate(with: cursorUpdate())
        view.terminal.write(osc22("pointer"))
        view.updatePointer()
        view.updatePointer()
        #expect(recorder.shown == [.text, .pointingHand])
        view.terminal.write(osc22("not-allowed"))
        view.updatePointer()
        #expect(recorder.shown.last == .notAllowed)
        // Coming in again shows it even though it did not change.
        view.cursorUpdate(with: cursorUpdate())
        #expect(recorder.shown.count == 4)
        #expect(recorder.shown.last == .notAllowed)
    }

    @Test func theLinkHandWinsWhileCommandIsHeld() {
        let (view, recorder) = view(osc22("crosshair") + "go https://example.com/a now")
        view.mouseMoved(with: moved(view, column: 8, flags: .command))
        #expect(view.links.hovered != nil)
        #expect(recorder.shown.last == .pointingHand)
        // Off the link the program's shape comes back.
        view.mouseMoved(with: moved(view, column: 30, flags: .command))
        #expect(recorder.shown.last == .crosshair)
        // A program that asks for another shape while the hand shows does
        // not take it away.
        view.mouseMoved(with: moved(view, column: 8, flags: .command))
        view.terminal.write(osc22("grab"))
        view.updatePointer()
        #expect(recorder.shown.last == .pointingHand)
        view.mouseMoved(with: moved(view, column: 8))
        #expect(recorder.shown.last == .openHand)
    }

    /// NSCursor's `==` is not identity for its shared pointers, so `===`.
    @Test func eachShapeHasAMacOSPointer() {
        #expect(NSCursor.shaped(.arrow) === NSCursor.arrow)
        #expect(NSCursor.shaped(.text) === NSCursor.iBeam)
        #expect(NSCursor.shaped(.verticalText) === NSCursor.iBeamCursorForVerticalLayout)
        #expect(NSCursor.shaped(.pointingHand) === NSCursor.pointingHand)
        #expect(NSCursor.shaped(.closedHand) === NSCursor.closedHand)
        #expect(NSCursor.shaped(.notAllowed) === NSCursor.operationNotAllowed)
        #expect(NSCursor.shaped(.dragCopy) === NSCursor.dragCopy)
        #expect(NSCursor.shaped(.contextualMenu) === NSCursor.contextualMenu)
        #expect(NSCursor.shaped(.columnResize) === NSCursor.columnResize)
        #expect(NSCursor.shaped(.zoomIn) === NSCursor.zoomIn)
        #expect(
            NSCursor.shaped(.frameResize(.top, outwardOnly: true))
                === NSCursor.frameResize(position: .top, directions: .outward))
        #expect(
            NSCursor.shaped(.frameResize(.topLeft, outwardOnly: false))
                === NSCursor.frameResize(position: .topLeft, directions: .all))
    }

    @Test func typingHidesThePointer() {
        let (view, recorder) = view()
        view.keyDown(with: key("a", code: kVK_ANSI_A))
        #expect(recorder.hidden == 1)
        // A key for the menus is not typing.
        view.keyDown(with: key("c", code: kVK_ANSI_C, flags: .command))
        #expect(recorder.hidden == 1)
    }

    @Test func typingKeepsThePointerWhenTheConfigSaysSo() {
        let (view, recorder) = view(settings: Settings(config: ConfigFile(text: "[mouse]\nhide_while_typing = false\n")))
        view.keyDown(with: key("a", code: kVK_ANSI_A))
        #expect(recorder.hidden == 0)
    }

    /// A tab behind, or a window under another, has output and keys but
    /// leaves the pointer to the window in front.
    @Test func aWindowBehindLeavesThePointerAlone() {
        let (view, recorder) = view(inFront: false)
        view.terminal.write(osc22("crosshair"))
        view.updatePointer()
        view.keyDown(with: key("a", code: kVK_ANSI_A))
        #expect(recorder.shown.isEmpty)
        #expect(recorder.hidden == 0)
    }

    /// With no window the view sets and hides nothing: the default gate
    /// keeps a test that types from hiding the person's pointer.
    @Test func noWindowIsNotInFront() {
        #expect(!PointerShapeState().inFront(nil))
    }
}
