import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// `[keybindings]` in the view: each action through made key events, with
/// the bytes, the menu's action and tmux recorded, and one run against a
/// real tmux on a server of the test's own. No window is shown.
@MainActor @Suite struct TerminalViewKeyBindingsTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    /// A menu target that records what it was sent.
    @MainActor final class Target: NSObject, NSMenuItemValidation {
        var enabled = true
        @objc func act(_ sender: Any?) {}
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { enabled }
    }

    private final class Recorder {
        var sent: [String] = []
        var menu: [(Selector, AnyObject)] = []
    }

    /// A view with `lines` as its `[keybindings]`, its bytes and menu
    /// actions recorded, over a menu `Window › Move Tab to New Window…`
    /// whose target is `target`.
    private func view(_ lines: String, target: Target = Target()) -> (TerminalView, Recorder) {
        var settings = Settings(config: ConfigFile(text: "[keybindings]\n" + lines + "\n"))
        settings.shell = "/bin/cat"
        let view = TerminalView(settings: settings, environment: [:])
        let recorder = Recorder()
        view.keyBindings.output = { recorder.sent.append(String(decoding: $0, as: UTF8.self)) }
        view.keyBindings.send = { action, target, _ in recorder.menu.append((action, target)) }
        let main = NSMenu(title: "Main")
        let app = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        app.submenu = NSMenu(title: "")
        app.submenu?.addItem(NSMenuItem(title: "About", action: #selector(Target.act(_:)), keyEquivalent: ""))
        let windowMenu = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowMenu.submenu = NSMenu(title: "Window")
        let move = NSMenuItem(title: "Move Tab to New Window…", action: #selector(Target.act(_:)), keyEquivalent: "")
        move.target = target
        windowMenu.submenu?.addItem(move)
        main.addItem(app)
        main.addItem(windowMenu)
        view.keyBindings.menu = { main }
        view.keyBindings.tmux = { nil }
        return (view, recorder)
    }

    private func key(
        _ code: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = [], repeats: Bool = false
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: repeats, keyCode: code)!
    }

    @Test func textAndKeysGoToTheProgram() {
        let (view, recorder) = view(#""cmd+e" = "text:\e[A\u{6F1}"\#n"ctrl+b" = "keys:ctrl+a c up""#)
        view.keyDown(with: key(0x0E, "e", modifiers: .command))
        view.keyDown(with: key(0x0B, "\u{2}", modifiers: .control))
        // Typing repeats while the key is held.
        view.keyDown(with: key(0x0E, "e", modifiers: .command, repeats: true))
        #expect(recorder.sent == ["\u{1B}[A۱", "\u{1}", "c", "\u{1B}[A", "\u{1B}[A۱"])
        // The keys follow the program's modes: application cursor keys.
        recorder.sent = []
        view.terminal.write("\u{1B}[?1h")
        view.keyDown(with: key(0x0B, "\u{2}", modifiers: .control))
        #expect(recorder.sent == ["\u{1}", "c", "\u{1B}OA"])
        #expect(view.pressedKeys.isEmpty)
    }

    @Test func aPersianLayoutsCharacterIsTheSameKey() {
        let (view, recorder) = view(#""cmd+d" = "text:split""#)
        // With a Persian input source the key of D types "ی".
        view.keyDown(with: key(0x02, "ی", modifiers: .command))
        #expect(recorder.sent == ["split"])
    }

    @Test func aMenuItemRunsByItsPathOrItsSelector() {
        let target = Target()
        let (view, recorder) = view(
            """
            "cmd+m" = "menu:window > move tab to new window"
            "cmd+j" = "menu:Elabrava > About"
            "cmd+u" = "menu:Window > Nothing Here"
            "cmd+i" = "menu:copy:"
            """, target: target)
        view.keyDown(with: key(0x2E, "m", modifiers: .command))
        #expect(recorder.menu.count == 1)
        #expect(recorder.menu.first?.0 == #selector(Target.act(_:)))
        #expect(recorder.menu.first?.1 === target)
        // Once per press: holding the key does not run it again.
        view.keyDown(with: key(0x2E, "m", modifiers: .command, repeats: true))
        #expect(recorder.menu.count == 1)
        // An item its target disables does not run.
        target.enabled = false
        view.keyDown(with: key(0x2E, "m", modifiers: .command))
        #expect(recorder.menu.count == 1)
        // The app's menu, whose title is empty, is "Elabrava"; About has no
        // target that takes it here, so nothing runs.
        view.keyDown(with: key(0x26, "j", modifiers: .command))
        // An item that is not there runs nothing, and the key goes nowhere.
        view.keyDown(with: key(0x20, "u", modifiers: .command))
        #expect(recorder.menu.count == 1)
        #expect(recorder.sent.isEmpty)
        // A selector goes to the object of the responder chain that takes it.
        view.keyDown(with: key(0x22, "i", modifiers: .command))
        #expect(recorder.menu.count == 2)
        #expect(recorder.menu.last?.0 == #selector(TerminalView.copy(_:)))
        #expect(recorder.menu.last?.1 === view)
    }

    @Test func theMenuPathFindsSubmenus() throws {
        let main = NSMenu(title: "Main")
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "Edit")
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        find.submenu = NSMenu(title: "Find")
        let item = NSMenuItem(title: "Find…", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "f")
        find.submenu?.addItem(item)
        edit.submenu?.addItem(find)
        main.addItem(edit)
        #expect(TerminalView.menuItem(.path(["Edit", "Find", "Find"]), in: main) === item)
        #expect(TerminalView.menuItem(.path(["Edit", "Find"]), in: main) == nil)
        #expect(TerminalView.menuItem(.path(["Edit", "Find", "Find", "More"]), in: main) == nil)
        #expect(TerminalView.menuItem(.selector("performTextFinderAction:"), in: main) === item)
        #expect(TerminalView.menuItem(.selector("noSuchAction:"), in: main) == nil)
    }

    /// A binding wins over the menus: AppKit asks the key window's views
    /// first, and the view takes the chord; `none` gives it to the program.
    @Test func aBindingComesBeforeTheMenus() {
        let (view, recorder) = view(#""cmd+k" = "none"\#n"cmd+e" = "text:x""#)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.makeFirstResponder(view)
        defer { view.hangUp() }
        #expect(view.performKeyEquivalent(with: key(0x0E, "e", modifiers: .command)))
        #expect(recorder.sent == ["x"])
        #expect(view.performKeyEquivalent(with: key(0x28, "k", modifiers: .command)))
        // The key went to the encoder, which sends its release later.
        #expect(view.pressedKeys.contains(0x28))
        // An unbound chord is left to the menus.
        #expect(!view.performKeyEquivalent(with: key(0x2D, "n", modifiers: .command)))
        // Not while another view (the find bar's field) has the keys.
        window.makeFirstResponder(nil)
        #expect(!view.performKeyEquivalent(with: key(0x0E, "e", modifiers: .command)))
        #expect(recorder.sent == ["x"])
    }

    @Test func tmuxInATabWithNoTmuxDoesNothing() {
        let (view, recorder) = view(#""cmd+d" = "tmux:split-window -h""#)
        view.keyDown(with: key(0x02, "d", modifiers: .command))
        #expect(recorder.sent.isEmpty)
        #expect(recorder.menu.isEmpty)
    }

    /// `tmux:` through the view against a real tmux: a client on the view's
    /// pty, of a server of the test's own, splits its window.
    @Test(.enabled(if: tmux != nil)) func tmuxRunsInTheTabsClient() async throws {
        let tmux = try #require(Self.tmux)
        let server = "elabrava-test-\(getpid())-keys"
        func run(_ arguments: String...) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        _ = try run("-f", "/dev/null", "new-session", "-d", "-s", "t", "-x", "80", "-y", "20", "exec cat")
        _ = try run("new-session", "-d", "-s", "other", "exec cat")
        let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        defer {
            _ = try? run("kill-server")
            // tmux leaves its socket behind.
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        let (view, _) = view(#""cmd+d" = "tmux:split-window -h 'exec cat' ; rename-window bound""#)
        view.keyBindings.tmux = { (tmux, TmuxTabs.outside(ProcessInfo.processInfo.environment), server) }
        var outcomes: [KeyBindings.TmuxOutcome] = []
        view.keyBindings.onTmux = { outcomes.append($0) }
        view.pty = try Pty(
            command: tmux, arguments: ["-L", server, "attach", "-t", "t"],
            environment: TmuxTabs.outside(ProcessInfo.processInfo.environment), columns: 80, rows: 20, login: false,
            onOutput: { view.terminal.write($0) }, onExit: {})
        defer { view.hangUp() }
        var deadline = Date.now + 30
        while try run("list-clients", "-F", "#{client_pid}").isEmpty, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        view.keyDown(with: key(0x02, "d", modifiers: .command))
        deadline = Date.now + 30
        while outcomes.isEmpty, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(outcomes == [.ran])
        #expect(try run("list-panes", "-t", "t", "-F", "#{pane_index}") == "0\n1\n")
        #expect(try run("list-windows", "-t", "t", "-F", "#{window_name}") == "bound\n")
        #expect(try run("list-panes", "-t", "other", "-F", "#{pane_index}") == "0\n")
    }

    nonisolated static let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }
}
