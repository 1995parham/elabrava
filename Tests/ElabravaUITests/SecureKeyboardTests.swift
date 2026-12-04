import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// The owner of secure input with a recorder in place of Carbon's calls, so
/// a test never turns secure input on for the person's Mac, and a view
/// whose pty runs `stty -echo` as a password prompt does.
@MainActor @Suite struct SecureKeyboardTests {
    init() { TerminalFonts.register() }

    private final class Recorder {
        var calls: [String] = []
    }

    private func keyboard(
        _ options: SecureInput.Options, front: @escaping () -> TerminalView?, views: [TerminalView] = []
    ) -> (SecureKeyboard, Recorder) {
        let recorder = Recorder()
        let keyboard = SecureKeyboard(options: options, front: front, views: { views })
        keyboard.enable = { recorder.calls.append("enable") }
        keyboard.disable = { recorder.calls.append("disable") }
        return (keyboard, recorder)
    }

    /// A view whose program turns echo off, prints `ready`, and waits for a line.
    private func promptView(_ settings: Settings = .standard) async throws -> TerminalView {
        let view = TerminalView(settings: settings, environment: [:])
        var output = ""
        view.pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "stty -echo; printf ready; read line; stty echo; printf done; read line"],
            environment: [:], columns: 40, rows: 5, login: false,
            onOutput: { output += String(decoding: $0, as: UTF8.self) },
            onExit: {})
        let deadline = Date.now + 30
        while !output.contains("ready"), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(output.contains("ready"), "no ready mark in 30 s")
        return view
    }

    @Test func aPasswordPromptInFrontTurnsItOnAndShowsTheLock() async throws {
        let view = try await promptView()
        var title = ""
        view.onTitle = { title = $0 }
        let (keyboard, recorder) = keyboard(.init(manual: false, automatic: true), front: { view })
        keyboard.refresh()
        #expect(view.passwordPrompt)
        #expect(view.wantsSecureInput)
        #expect(keyboard.isOn)
        #expect(title == "🔒 Elabrava")
        keyboard.refresh()
        #expect(recorder.calls == ["enable"])

        // The password is typed: echo comes back.
        let deadline = Date.now + 30
        view.pty?.write(Data("\n".utf8))
        while view.passwordPrompt, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            keyboard.refresh()
        }
        #expect(!view.passwordPrompt)
        #expect(title == "Elabrava")
        #expect(recorder.calls == ["enable", "disable"])
        keyboard.stop()
        #expect(recorder.calls == ["enable", "disable"])
        view.hangUp()
    }

    /// The output path asks the owner at once only when the prompt starts
    /// or ends, not on each chunk.
    @Test func aCheckSaysWhenThePromptChanged() async throws {
        let view = try await promptView()
        let (keyboard, recorder) = keyboard(.init(manual: false, automatic: true), front: { view })
        view.onPasswordPrompt = { keyboard.refresh() }
        if view.checkPasswordPrompt() { view.onPasswordPrompt?() }
        #expect(recorder.calls == ["enable"])
        #expect(!view.checkPasswordPrompt())
        keyboard.stop()
        view.hangUp()
    }

    /// The Return that ends a password reads the modes again a moment
    /// later, with no output and no poll, and tells the owner.
    @Test func theReturnAfterAPasswordEndsThePrompt() async throws {
        let view = TerminalView(settings: .standard, environment: [:])
        view.pty = try Pty(
            command: "/bin/zsh", arguments: ["-f", "-c", "read -s line; read line"], environment: [:], columns: 40,
            rows: 5, login: false, onOutput: { _ in }, onExit: {})
        var told = 0
        view.onPasswordPrompt = { told += 1 }
        var deadline = Date.now + 30
        while !view.checkPasswordPrompt(), Date.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(view.passwordPrompt)
        // Not a line yet: nothing is read again.
        view.send("not-a-real-password")
        try await Task.sleep(for: .milliseconds(150))
        #expect(view.passwordPrompt)
        view.send("\r")
        deadline = Date.now + 30
        while view.passwordPrompt, Date.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!view.passwordPrompt)
        // The Return ended the prompt, not the program's end: it waits in its second read.
        #expect(view.pty?.localModes != nil)
        #expect(told == 1)
        view.hangUp()
    }

    @Test func automaticOffLeavesAPromptAlone() async throws {
        var settings = Settings.standard
        settings.security.automatic = false
        let view = try await promptView(settings)
        let (keyboard, recorder) = keyboard(settings.security, front: { view })
        keyboard.refresh()
        #expect(view.passwordPrompt)
        #expect(!view.wantsSecureInput)
        #expect(recorder.calls.isEmpty)
        view.hangUp()
    }

    /// No terminal with the keys (the app behind, or another window key):
    /// off, and on again when a terminal has them.
    @Test func theManualSwitchFollowsTheKeys() {
        let view = TerminalView(settings: .standard, environment: [:])
        var front: TerminalView? = view
        let (keyboard, recorder) = keyboard(.init(manual: false, automatic: true), front: { front }, views: [view])
        view.secureManual = { keyboard.manual }
        view.hasKeys = { keyboard.keyed === view }
        var title = ""
        view.onTitle = { title = $0 }
        keyboard.refresh()
        #expect(recorder.calls.isEmpty)
        keyboard.toggle()
        #expect(keyboard.manual)
        #expect(title == "🔒 Elabrava")
        front = nil
        keyboard.refresh()
        front = view
        keyboard.refresh()
        #expect(recorder.calls == ["enable", "disable", "enable"])
        // A reload with the same `secure_input` keeps the menu's choice; a new value takes over.
        keyboard.apply(.init(manual: false, automatic: true))
        #expect(keyboard.manual)
        keyboard.apply(.init(manual: true, automatic: true))
        keyboard.apply(.init(manual: false, automatic: true))
        #expect(!keyboard.manual)
        #expect(title == "Elabrava")
        keyboard.stop()
        #expect(recorder.calls == ["enable", "disable", "enable", "disable"])
    }

    /// `secure_input = true` and the app started behind, so no terminal
    /// ever had the keys: the lock shows on the tab that gets them next,
    /// and secure input waits for the app to come to the front.
    @Test func theManualLockShowsBeforeAnyTabHadTheKeys() {
        let first = TerminalView(settings: .standard, environment: [:])
        let other = TerminalView(settings: .standard, environment: [:])
        var front: TerminalView?
        let (keyboard, recorder) = keyboard(.init(manual: true, automatic: true), front: { front }, views: [first, other])
        keyboard.next = { first }
        var titles: [ObjectIdentifier: String] = [:]
        for view in [first, other] {
            view.secureManual = { keyboard.manual }
            view.hasKeys = { keyboard.keyed === view }
            view.onTitle = { titles[ObjectIdentifier(view)] = $0 }
        }
        keyboard.refresh()
        #expect(keyboard.keyed === first)
        #expect(titles[ObjectIdentifier(first)] == "🔒 Elabrava")
        #expect(titles[ObjectIdentifier(other)] == nil)
        #expect(recorder.calls.isEmpty)
        // The app comes to the front with the other tab: the lock moves.
        front = other
        keyboard.refresh()
        #expect(titles[ObjectIdentifier(first)] == "Elabrava")
        #expect(titles[ObjectIdentifier(other)] == "🔒 Elabrava")
        #expect(recorder.calls == ["enable"])
        // Behind again: the tab that had the keys keeps the lock.
        front = nil
        keyboard.refresh()
        #expect(keyboard.keyed === other)
        keyboard.stop()
    }

    /// The person's choice locks the title of the tab with the keys only;
    /// a password prompt locks its own tab, in front or behind.
    @Test func theLockShowsOnlyInTheTabThatWantsIt() async throws {
        let first = TerminalView(settings: .standard, environment: [:])
        let second = TerminalView(settings: .standard, environment: [:])
        let prompt = try await promptView()
        var front: TerminalView? = first
        let (keyboard, recorder) = keyboard(
            .init(manual: false, automatic: true), front: { front }, views: [first, second, prompt])
        var titles: [ObjectIdentifier: String] = [:]
        for view in [first, second, prompt] {
            view.secureManual = { keyboard.manual }
            view.hasKeys = { keyboard.keyed === view }
            view.onTitle = { titles[ObjectIdentifier(view)] = $0 }
        }
        func title(_ view: TerminalView) -> String? { titles[ObjectIdentifier(view)] }
        keyboard.refresh()
        prompt.checkPasswordPrompt()
        // Automatic: the prompt behind has the lock, the tab in front not.
        #expect(title(prompt) == "🔒 Elabrava")
        #expect(!first.wantsSecureInput)
        #expect(recorder.calls.isEmpty)
        // The menu's choice: the tab in front too, not the other one.
        keyboard.toggle()
        #expect(title(first) == "🔒 Elabrava")
        #expect(title(second) == "Elabrava")
        #expect(title(prompt) == "🔒 Elabrava")
        // The keys move: the lock moves with them.
        front = second
        keyboard.refresh()
        #expect(title(first) == "Elabrava")
        #expect(title(second) == "🔒 Elabrava")
        // The app behind: the tab that had the keys keeps the lock.
        front = nil
        keyboard.refresh()
        #expect(title(second) == "🔒 Elabrava")
        #expect(recorder.calls == ["enable", "disable"])
        keyboard.stop()
        prompt.hangUp()
    }

    @Test func theMenuItemShowsTheChoice() throws {
        _ = NSApplication.shared
        let items = ElabravaApp.menu().items.first?.submenu?.items ?? []
        let item = try #require(items.first { $0.title == "Secure Keyboard Entry" })
        let app = ElabravaApp()
        let (keyboard, _) = keyboard(.init(manual: false, automatic: true), front: { nil })
        app.secureKeyboard = keyboard
        #expect(app.validateMenuItem(item))
        #expect(item.state == .off)
        app.toggleSecureKeyboardEntry(item)
        #expect(app.validateMenuItem(item))
        #expect(item.state == .on)
        keyboard.stop()
    }
}
