import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Broadcast input (Window › Broadcast Input) in tabs of one window that is
/// never ordered in. Each tab runs `cat` (one reads a password: `stty
/// -echo`) and the bytes it would get go to a recorder, so no key reaches a
/// program; pastes come from a pasteboard of the test's own, and the
/// question goes to a recorder.
@MainActor @Suite struct TerminalViewBroadcastTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    /// What each tab got, by tab id.
    private final class Recorder {
        var typed: [Int: String] = [:]
        var pasted: [Int: String] = [:]
        var questions: [PasteProtection.Question] = []
        var decide: ((Bool) -> Void)?
        var titles: [Int: String] = [:]

        func clear() {
            typed = [:]
            pasted = [:]
        }
    }

    private func terminals(_ recorder: Recorder) -> Terminals {
        let terminals = Terminals()
        terminals.orderIn = { _, _ in }
        terminals.makeWindow = { [broadcaster = terminals.broadcaster] id, command, _ in
            var settings = Settings.standard
            settings.shell = "/bin/sh"
            let view = TerminalView(settings: settings, environment: [:], command: command ?? "exec cat")
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 400, width: 500, height: 300), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.tabbingIdentifier = TerminalWindow.tabbing
            window.contentView = view
            window.broadcaster = broadcaster
            view.broadcaster = broadcaster
            view.typedOutput = { recorder.typed[id, default: ""] += String(decoding: $0, as: UTF8.self) }
            view.pasteGuard.output = { recorder.pasted[id, default: ""] += String(decoding: $0, as: UTF8.self) }
            view.pasteGuard.tmuxPane = { $0(.none) }
            view.onTitle = { recorder.titles[id] = $0 }
            return (window, view)
        }
        return terminals
    }

    /// Three tabs of one window, the first of which has the keys.
    private func window(_ terminals: Terminals, third: String? = nil) throws -> [(
        id: Int, window: NSWindow, view: TerminalView
    )] {
        let first = try #require(terminals.open())
        let second = try #require(terminals.open(beside: first.window))
        let third = try #require(terminals.open(command: third, beside: second.window))
        return [first, second, third]
    }

    private func key(_ code: Int, _ text: String, _ type: NSEvent.EventType = .keyDown) -> NSEvent {
        let flags: NSEvent.ModifierFlags = text.unicodeScalars.first.map { $0.value >= 0xF700 } == true ? [.function] : []
        return NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))!
    }

    private func type(_ view: TerminalView, _ code: Int, _ text: String) {
        view.keyDown(with: key(code, text))
        view.keyUp(with: key(code, text, .keyUp))
    }

    private static func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { $0.submenu.map(items) ?? [$0] }
    }

    @Test func theMenuItemTogglesTheWindowsBroadcastWithACheckMark() throws {
        let all = Self.items(ElabravaApp.menu())
        let item = try #require(all.first { $0.action == #selector(TerminalWindow.toggleBroadcast(_:)) })
        #expect(item.title == "Broadcast Input")
        #expect(item.keyEquivalent == "i")
        #expect(item.keyEquivalentModifierMask == [.command, .option])
        // No other item takes ⌥⌘I.
        #expect(all.filter { $0.keyEquivalent == "i" && $0.keyEquivalentModifierMask == [.command, .option] }.count == 1)

        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals)
        defer { terminals.tabs.forEach { $0.window.close() } }
        let window = try #require(tabs[0].window as? TerminalWindow)
        #expect(window.validateMenuItem(item))
        #expect(item.state == .off)
        window.toggleBroadcast(item)
        #expect(window.validateMenuItem(item))
        #expect(item.state == .on)
        // Every tab of the window shows it, in its title and in `list`.
        for tab in tabs {
            #expect(recorder.titles[tab.id]?.hasPrefix(Broadcast.mark + " ") == true)
            #expect(tab.view.inBroadcast)
        }
        var answer: ElabravaCore.Control.Response?
        terminals.handle(try ElabravaCore.Control.parse(#"{"id":1,"method":"list"}"#).get()) { answer = $0 }
        let listed = try #require(try answer?.outcome.get()["tabs"]?.array)
        #expect(listed.map { $0["broadcast"] } == [.bool(true), .bool(true), .bool(true)])

        (tabs[1].window as? TerminalWindow)?.toggleBroadcast(item)
        #expect(window.validateMenuItem(item))
        #expect(item.state == .off)
        for tab in tabs { #expect(recorder.titles[tab.id]?.hasPrefix(Broadcast.mark) == false) }
        // A window with no broadcaster, as the quick terminal's panel, has none.
        #expect(!terminals.broadcaster.broadcasts(in: NSPanel()))
        #expect(!TerminalWindow().validateMenuItem(item))
    }

    @Test func eachTabEncodesTheKeyWithItsOwnModes() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals)
        defer { terminals.tabs.forEach { $0.window.close() } }
        // The second tab's program asked for application cursor keys.
        tabs[1].view.terminal.write("\u{1b}[?1h")

        // No broadcast: only the tab with the keys gets them.
        type(tabs[0].view, kVK_ANSI_A, "a")
        #expect(recorder.typed == [tabs[0].id: "a"])
        recorder.clear()

        terminals.broadcaster.toggle(tabs[0].window)
        type(tabs[0].view, kVK_ANSI_L, "l")
        type(tabs[0].view, kVK_UpArrow, "\u{F700}")
        type(tabs[0].view, kVK_Return, "\r")
        #expect(recorder.typed[tabs[0].id] == "l\u{1b}[A\r")
        #expect(recorder.typed[tabs[1].id] == "l\u{1b}OA\r")
        #expect(recorder.typed[tabs[2].id] == "l\u{1b}[A\r")
        // Each release went to the tab that got the press.
        for tab in tabs { #expect(tab.view.pressedKeys.isEmpty) }

        // Text from an input method goes as text.
        recorder.clear()
        tabs[0].view.insertText("سلام", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(recorder.typed == [tabs[0].id: "سلام", tabs[1].id: "سلام", tabs[2].id: "سلام"])

        // The control socket's keys are never broadcast.
        recorder.clear()
        let send = try ElabravaCore.Control.parse(#"{"id":2,"method":"send","params":{"tab":\#(tabs[0].id),"text":"x"}}"#).get()
        terminals.handle(send) { _ in }
        #expect(recorder.typed == [tabs[0].id: "x"])
    }

    @Test func aTabThatReadsAPasswordGetsNoKeys() async throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals, third: "stty -echo; exec cat")
        defer { terminals.tabs.forEach { $0.window.close() } }
        let deadline = Date.now + 30
        while Date.now < deadline {
            tabs[2].view.checkPasswordPrompt()
            if tabs[2].view.passwordPrompt { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(tabs[2].view.passwordPrompt, "no password prompt in 30 s")
        terminals.broadcaster.toggle(tabs[0].window)

        type(tabs[0].view, kVK_ANSI_L, "l")
        #expect(recorder.typed == [tabs[0].id: "l", tabs[1].id: "l"])
        // It stays in the broadcast, with the mark.
        #expect(tabs[2].view.inBroadcast)
        // A password typed in it goes nowhere else.
        recorder.clear()
        type(tabs[2].view, kVK_ANSI_S, "s")
        #expect(recorder.typed == [tabs[2].id: "s"])
    }

    @Test func aPasteGoesToEveryTabAndAsksOnce() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals)
        defer { terminals.tabs.forEach { $0.window.close() } }
        let board = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let key = tabs[0].view
        key.clipboard.pasteboard = board
        key.pasteGuard.ask = { question, answer in
            recorder.questions.append(question)
            recorder.decide = answer
        }
        // The second tab's program asked for bracketed paste.
        tabs[1].view.terminal.write("\u{1b}[?2004h")
        terminals.broadcaster.toggle(tabs[0].window)

        board.clearContents()
        board.setString("uptime", forType: .string)
        key.paste(nil)
        #expect(recorder.questions.isEmpty)
        #expect(recorder.pasted == [tabs[0].id: "uptime", tabs[1].id: "\u{1b}[200~uptime\u{1b}[201~", tabs[2].id: "uptime"])

        // Lines ask once, on the tab with the keys, also when that tab's
        // program has bracketed paste; the answer goes for all.
        recorder.clear()
        board.clearContents()
        board.setString("cd /\nls\n", forType: .string)
        key.paste(nil)
        #expect(recorder.pasted.isEmpty)
        #expect(recorder.questions.map(\.title) == ["Paste 2 lines into 3 tabs?"])
        recorder.decide?(false)
        #expect(recorder.pasted.isEmpty)
        key.paste(nil)
        recorder.decide?(true)
        #expect(recorder.questions.count == 2)
        #expect(
            recorder.pasted == [
                tabs[0].id: "cd /\rls\r", tabs[1].id: "\u{1b}[200~cd /\nls\n\u{1b}[201~", tabs[2].id: "cd /\rls\r",
            ])

        // Without paste protection nothing asks.
        recorder.clear()
        for tab in tabs { tab.view.settings.clipboard.pasteProtection = false }
        key.paste(nil)
        #expect(recorder.questions.count == 2)
        #expect(recorder.pasted.count == 3)
    }

    @Test func aTabThatMovesOutLeavesAndANewTabJoins() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals)
        defer { terminals.tabs.forEach { $0.window.close() } }
        terminals.broadcaster.toggle(tabs[0].window)

        tabs[2].window.moveTabToNewWindow(nil)
        #expect(!tabs[2].view.inBroadcast)
        #expect(recorder.titles[tabs[2].id]?.hasPrefix(Broadcast.mark) == false)
        let joined = try #require(terminals.open(beside: tabs[0].window))
        #expect(joined.view.inBroadcast)
        #expect(recorder.titles[joined.id]?.hasPrefix(Broadcast.mark + " ") == true)

        type(tabs[0].view, kVK_ANSI_L, "l")
        #expect(recorder.typed == [tabs[0].id: "l", tabs[1].id: "l", joined.id: "l"])
        // The tab that left types for itself only.
        recorder.clear()
        type(tabs[2].view, kVK_ANSI_L, "l")
        #expect(recorder.typed == [tabs[2].id: "l"])
    }

    @Test func closingTheWindowEndsItsBroadcast() throws {
        let recorder = Recorder()
        let terminals = terminals(recorder)
        let tabs = try window(terminals)
        defer { terminals.tabs.forEach { $0.window.close() } }
        let group = try #require(tabs[0].window.tabGroup)
        terminals.broadcaster.toggle(tabs[0].window)
        tabs[1].window.close()
        tabs[2].window.close()
        #expect(terminals.broadcaster.broadcasts(in: tabs[0].window))
        tabs[0].window.close()
        #expect(!terminals.broadcaster.isOn(group))
    }
}
