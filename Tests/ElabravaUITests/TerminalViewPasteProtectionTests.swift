import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Paste protection through ⌘V's action and a drop, on a pasteboard of
/// the test's own, so the person's clipboard is never touched. The
/// question and the bytes go to recorders, with no window; the tmux lookup
/// is recorded too, but for the tests that run the view's own lookup on a
/// pty, one of them with a real tmux on a server of the test's own.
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

    /// A drop of text goes through the same check as ⌘V.
    @Test func aDropOfLinesWaitsForThePerson() {
        let (view, recorder) = view("")
        let board = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("cd /\nrm -rf tmp\n", forType: .string)
        #expect(view.performDragOperation(Drop(board)))
        #expect(recorder.sent.isEmpty)
        #expect(recorder.questions.map(\.title) == ["Paste 2 lines?"])
        recorder.decide?(true)
        #expect(recorder.sent == ["cd /\rrm -rf tmp\r"])
    }

    /// The view's own tmux lookup, on a pty whose foreground program is
    /// not tmux: the terminal's mode decides at once, with no hop to
    /// another queue, so the paste keeps its place among the keys.
    @Test func withNoTmuxInFrontTheModeDecidesAtOnce() async throws {
        let (view, recorder) = view("a\nb")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.pasteGuard.tmuxPane = nil
        view.pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf '\\033[?2004h'; exec cat"], environment: [:], columns: 40,
            rows: 5, login: false, onOutput: { view.terminal.write($0) }, onExit: {})
        defer { view.hangUp() }
        let deadline = Date.now + 30
        while !view.terminal.bracketedPaste, Date.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        view.paste(nil)
        #expect(recorder.questions.isEmpty)
        #expect(recorder.sent == ["\u{1b}[200~a\nb\u{1b}[201~"])
    }

    /// The view's own tmux lookup with a real tmux client on its pty and a
    /// server of the test's own: the `cat` pane, which never asked, gets
    /// the question, though tmux keeps 2004 on; the pane that set it gets
    /// the paste at once.
    @Test(.enabled(if: tmux != nil)) func aRealTmuxPaneDecides() async throws {
        let tmux = try #require(Self.tmux)
        let server = "elabrava-test-\(getpid())-view"
        @discardableResult func run(_ arguments: String...) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        try run("-f", "/dev/null", "new-session", "-d", "-s", "t", "-x", "80", "-y", "20", "exec cat")
        let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        let socket = "\(folder)/tmux-\(getuid())/\(server)"
        defer {
            _ = try? run("kill-server")
            // tmux leaves its socket behind.
            try? FileManager.default.removeItem(atPath: socket)
        }
        try run("split-window", "-t", "t", "printf '\\033[?2004h'; exec cat")
        try run("select-pane", "-t", "t.0")

        let (view, recorder) = view("a\nb")
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.pasteGuard.tmuxPane = nil
        view.pty = try Pty(
            command: tmux, arguments: ["-L", server, "attach", "-t", "t"], environment: ["HOME": NSHomeDirectory()],
            columns: 80, rows: 20, login: false, onOutput: { view.terminal.write($0) }, onExit: {})
        defer { view.hangUp() }
        var deadline = Date.now + 30
        while !view.terminal.bracketedPaste, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        view.paste(nil)
        deadline = Date.now + 30
        while recorder.questions.isEmpty, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(recorder.questions.map(\.title) == ["Paste 2 lines?"])
        #expect(recorder.sent.isEmpty)
        recorder.decide?(false)
        try run("select-pane", "-t", "t.1")
        view.paste(nil)
        deadline = Date.now + 30
        while recorder.sent.isEmpty, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(recorder.questions.count == 1)
        #expect(recorder.sent == ["\u{1b}[200~a\nb\u{1b}[201~"])
    }

    nonisolated static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    /// The sheet: Cancel first, so Return and Escape cancel, and Paste
    /// marked as a risky action, with the text's start under the message.
    @Test func theSheetMakesCancelTheDefault() throws {
        @MainActor final class Clicks: NSObject {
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

/// A drag of the test's own pasteboard, for `performDragOperation`.
@MainActor private final class Drop: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
