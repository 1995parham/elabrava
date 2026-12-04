import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The view's clipboard: OSC 52, a read that asks, copy on select and the
/// notice, on a pasteboard of the test's own, so the person's clipboard is
/// never touched. No window, no shell.
@MainActor @Suite struct TerminalViewClipboardTests {
    init() { TerminalFonts.register() }

    private func view(_ clipboard: Clipboard.Options = Settings.standard.clipboard) -> TerminalView {
        var settings = Settings.standard
        settings.clipboard = clipboard
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 5 * view.cell.height + 2 * padding))
        view.clipboard.pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        return view
    }

    private func osc52(_ payload: String) -> String {
        "\u{1b}]52;c;\(Data(payload.utf8).base64EncodedString())\u{07}"
    }

    private func mouse(_ type: NSEvent.EventType, _ view: TerminalView, column: Double, time: TimeInterval) -> NSEvent {
        let padding = CGFloat(Settings.standard.padding)
        let point = NSPoint(
            x: padding + CGFloat(column) * view.cell.width, y: view.bounds.height - padding - view.cell.height / 2)
        return NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    @Test func aProgramWritesThePasteboard() {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write(osc52("hola سلام"))
        #expect(view.clipboard.pasteboard.string(forType: .string) == "hola سلام")
        view.terminal.write("\u{1b}]52;c;\u{07}")
        #expect(view.clipboard.pasteboard.string(forType: .string) == nil)
    }

    @Test func aDeniedWriteLeavesThePasteboard() {
        let view = view(Clipboard.Options(write: .deny, read: .deny, copyOnSelect: false, notice: false))
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.clipboard.pasteboard.clearContents()
        view.clipboard.pasteboard.setString("mine", forType: .string)
        view.terminal.write(osc52("theirs"))
        #expect(view.clipboard.pasteboard.string(forType: .string) == "mine")
    }

    @Test func aReadThatAsksAnswersAfterThePersonDecides() {
        let view = view(Clipboard.Options(write: .allow, read: .ask, copyOnSelect: false, notice: false))
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.clipboard.pasteboard.clearContents()
        view.clipboard.pasteboard.setString("hi", forType: .string)
        var answers: [Data] = []
        var decide: ((Bool) -> Void)?
        view.clipboard.output = { answers.append($0) }
        var questions = 0
        view.clipboard.ask = { _, answer in
            questions += 1
            decide = answer
        }
        view.terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(answers.isEmpty)
        // A second and a third read while the question is up get the empty
        // answer, and no second question.
        view.terminal.write("\u{1b}]52;c;?\u{1b}\\")
        #expect(answers == [Data("\u{1b}]52;c;\u{1b}\\".utf8)])
        view.terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(answers.count == 2)
        #expect(questions == 1)
        decide?(true)
        #expect(answers.last == Data("\u{1b}]52;c;aGk=\u{07}".utf8))
        // Next time the person says no: the empty answer.
        view.terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(questions == 2)
        decide?(false)
        #expect(answers.last == Data("\u{1b}]52;c;\u{07}".utf8))
    }

    @Test func aReadThatAsksWithNoWindowIsRefused() {
        let view = view(Clipboard.Options(write: .allow, read: .ask, copyOnSelect: false, notice: false))
        defer { view.clipboard.pasteboard.releaseGlobally() }
        var answers: [Data] = []
        view.clipboard.output = { answers.append($0) }
        view.terminal.write("\u{1b}]52;c;?\u{07}")
        #expect(answers == [Data("\u{1b}]52;c;\u{07}".utf8)])
    }

    @Test func copyOnSelectCopiesAFinishedDrag() {
        for copyOnSelect in [false, true] {
            let view = view(Clipboard.Options(write: .allow, read: .deny, copyOnSelect: copyOnSelect, notice: true))
            defer { view.clipboard.pasteboard.releaseGlobally() }
            view.terminal.write("hola mar")
            view.mouseDown(with: mouse(.leftMouseDown, view, column: 0.2, time: 1))
            view.mouseDragged(with: mouse(.leftMouseDragged, view, column: 3.8, time: 1.1))
            #expect(view.clipboard.pasteboard.string(forType: .string) == nil)
            view.mouseUp(with: mouse(.leftMouseUp, view, column: 3.8, time: 1.2))
            #expect(view.clipboard.pasteboard.string(forType: .string) == (copyOnSelect ? "hola" : nil))
            let notice = view.subviews.compactMap { $0 as? CopyNotice }.first
            #expect(notice?.stringValue == (copyOnSelect ? "Copied 4 characters" : nil))
        }
    }

    @Test func theNoticeIsQuietByDefault() {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write(osc52("hola"))
        #expect(!view.subviews.contains { $0 is CopyNotice })
    }

    @Test func aLiveChangeReachesTheTerminal() {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        var settings = view.settings
        settings.clipboard.write = .deny
        view.apply(settings)
        view.terminal.write(osc52("no"))
        #expect(view.clipboard.pasteboard.string(forType: .string) == nil)
    }
}

/// A paste from another app, on a pasteboard of the test's own.
@MainActor @Suite struct TerminalViewPasteTests {
    private func pasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
    }

    @Test func copiedFilesPasteAsTheirPaths() {
        let view = TerminalView(settings: .standard, environment: [:])
        let board = pasteboard()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: "/tmp/a b.txt") as NSURL, URL(fileURLWithPath: "/tmp/c.txt") as NSURL])
        #expect(view.pastedText(from: board) == #"/tmp/a\ b.txt /tmp/c.txt"#)
    }

    @Test func copiedTextPastesAsItIs() {
        let view = TerminalView(settings: .standard, environment: [:])
        let board = pasteboard()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("https://example.com/a b", forType: .string)
        #expect(view.pastedText(from: board) == "https://example.com/a b")
    }
}
