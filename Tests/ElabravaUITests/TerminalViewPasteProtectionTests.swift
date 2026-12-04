import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Paste protection through ⌘V's action, on a pasteboard of the test's
/// own, so the person's clipboard is never touched. The question and the
/// bytes go to recorders; no window, no shell.
@MainActor @Suite struct TerminalViewPasteProtectionTests {
    private final class Recorder {
        var questions: [PasteProtection.Question] = []
        var decide: ((Bool) -> Void)?
        var sent: [String] = []
        var lookups = 0
    }

    private func view(_ text: String, protection: Bool = true, pane: PasteProtection.TmuxPane = .none) -> (
        TerminalView, Recorder
    ) {
        var settings = Settings.standard
        settings.clipboard.pasteProtection = protection
        let view = TerminalView(settings: settings, environment: [:])
        let board = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        board.clearContents()
        board.setString(text, forType: .string)
        view.clipboard.pasteboard = board
        let recorder = Recorder()
        view.pasteGuard.output = { recorder.sent.append(String(decoding: $0, as: UTF8.self)) }
        view.pasteGuard.ask = { question, answer in
            recorder.questions.append(question)
            recorder.decide = answer
        }
        view.pasteGuard.tmuxPane = { done in
            recorder.lookups += 1
            done(pane)
        }
        return (view, recorder)
    }

    @Test func oneLineGoesAtOnce() {
        let (view, recorder) = view("git status")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.paste(nil)
        #expect(recorder.questions.isEmpty)
        #expect(recorder.sent == ["git status"])
        #expect(recorder.lookups == 0)
    }

    @Test func linesWithoutBracketedPasteWaitForThePerson() {
        let (view, recorder) = view("cd /\nrm -rf tmp\n")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.paste(nil)
        #expect(recorder.sent.isEmpty)
        #expect(recorder.questions.map(\.title) == ["Paste 2 lines?"])
        #expect(recorder.questions.first?.preview == "cd /\nrm -rf tmp")
        // A second paste while the sheet is up is dropped.
        view.paste(nil)
        #expect(recorder.questions.count == 1)
        recorder.decide?(false)
        #expect(recorder.sent.isEmpty)
        // Asked again, the person pastes.
        view.paste(nil)
        #expect(recorder.questions.count == 2)
        recorder.decide?(true)
        #expect(recorder.sent == ["cd /\rrm -rf tmp\r"])
    }

    @Test func aProgramWithBracketedPasteGetsTheLinesAtOnce() {
        let (view, recorder) = view("a\nb")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write("\u{1b}[?2004h")
        view.paste(nil)
        #expect(recorder.questions.isEmpty)
        #expect(recorder.lookups == 1)
        #expect(recorder.sent == ["\u{1b}[200~a\nb\u{1b}[201~"])
    }

    /// A paste while the tmux server is asked is dropped.
    @Test func aPasteWhileTmuxIsAskedIsDropped() {
        let (view, recorder) = view("a\nb")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        var answer: ((PasteProtection.TmuxPane) -> Void)?
        view.pasteGuard.tmuxPane = { done in
            recorder.lookups += 1
            answer = done
        }
        view.terminal.write("\u{1b}[?2004h")
        view.paste(nil)
        view.paste(nil)
        #expect(recorder.lookups == 1)
        answer?(.known(true))
        #expect(recorder.sent == ["\u{1b}[200~a\nb\u{1b}[201~"])
    }

    /// tmux keeps 2004 on for every pane: its active pane decides.
    @Test func inTmuxThePaneDecides() {
        for (pane, asks) in [(PasteProtection.TmuxPane.known(true), false), (.known(false), true), (.unknown, true)] {
            let (view, recorder) = view("a\nb", pane: pane)
            defer { view.clipboard.pasteboard.releaseGlobally() }
            view.terminal.write("\u{1b}[?2004h")
            view.paste(nil)
            #expect(recorder.questions.isEmpty == !asks, "\(pane)")
            recorder.decide?(true)
            // What goes is framed for tmux, which drops the frame for the pane.
            #expect(recorder.sent == ["\u{1b}[200~a\nb\u{1b}[201~"], "\(pane)")
        }
    }

    @Test func theEndOfAPasteAsksAlsoWhenBracketed() {
        let (view, recorder) = view("x\u{1b}[201~ls")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write("\u{1b}[?2004h")
        view.paste(nil)
        #expect(recorder.questions.first?.message.contains("ESC [201~") == true)
        recorder.decide?(true)
        // The encoder makes its ESC a space: the frame holds.
        #expect(recorder.sent == ["\u{1b}[200~x [201~ls\u{1b}[201~"])
    }

    @Test func turnedOffNothingAsks() {
        let (view, recorder) = view("a\nb", protection: false)
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.paste(nil)
        #expect(recorder.questions.isEmpty)
        #expect(recorder.sent == ["a\rb"])
    }

    /// A question with no recorder and no window pastes nothing.
    @Test func withNoWindowNothingIsPasted() {
        let (view, recorder) = view("a\nb")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.pasteGuard.ask = nil
        view.paste(nil)
        #expect(recorder.sent.isEmpty)
    }

    /// The sheet: Cancel first, so Return and Escape cancel, and Paste
    /// marked as a risky action, with the text's start under the message.
    @Test func theSheetMakesCancelTheDefault() throws {
        final class Clicks: NSObject {
            var titles: [String] = []
            @objc func click(_ sender: NSButton) { titles.append(sender.title) }
        }
        let question = PasteProtection.question(for: "ls\npwd\n", reasons: [.lineEnd])
        for (key, code) in [("\r", UInt16(36)), ("\u{1b}", UInt16(53))] {
            let alert = TerminalView.pasteAlert(question)
            alert.layout()
            #expect(alert.messageText == "Paste 2 lines?")
            #expect(alert.buttons.map(\.title) == ["Cancel", "Paste"])
            #expect(alert.buttons[0].keyEquivalent == "\r")
            #expect(alert.buttons[1].keyEquivalent == "")
            #expect(alert.buttons[1].hasDestructiveAction)
            let preview = try #require(alert.accessoryView as? PastePreview)
            #expect(preview.label.stringValue == "ls\npwd")
            // The buttons' clicks go to a recorder instead of ending a sheet.
            let clicks = Clicks()
            for button in alert.buttons {
                button.target = clicks
                button.action = #selector(Clicks.click(_:))
            }
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            #expect(alert.window.performKeyEquivalent(with: event))
            #expect(clicks.titles == ["Cancel"], "\(key.debugDescription)")
        }
    }
}
