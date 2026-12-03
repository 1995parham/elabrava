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
            environment: [:], columns: 40, rows: 5, onOutput: { output += String(decoding: $0, as: UTF8.self) },
            onExit: {})
        let deadline = Date.now + 5
        while !output.contains("ready"), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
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
        let deadline = Date.now + 5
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
