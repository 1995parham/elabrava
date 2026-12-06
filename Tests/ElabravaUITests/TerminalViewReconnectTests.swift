import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// An ssh tab whose connection drops (`[tmux] reconnect`), with a fake ssh
/// as the tab's shell: it ends with 255 the first time and prints a mark
/// the second, through the real pty, in a window that is never shown.
@MainActor @Suite struct TerminalViewReconnectTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    /// A folder with `ssh`, a script that counts its runs in `runs` and
    /// does what `runs` asks of each run, in order.
    private func fakeSSH(_ runs: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-reconnect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var script = "#!/bin/sh\nruns=$(cat \"$FAKE_SSH/runs\" 2>/dev/null || echo 0)\nruns=$((runs + 1))\n"
        script += "echo $runs > \"$FAKE_SSH/runs\"\ncase $runs in\n"
        for (index, run) in runs.enumerated() { script += "\(index + 1)) \(run) ;;\n" }
        script += "esac\n"
        let ssh = folder.appending(path: "ssh")
        try script.write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path)
        return folder
    }

    /// The view of an ssh tab of `web1` in a window that is not shown, wide
    /// enough for the app's lines not to wrap; the
    /// fake ssh is the shell, so the tab runs no login shell.
    private func view(
        _ folder: URL, mode: ReconnectMode, schedule: [TimeInterval] = Reconnect.delays
    ) -> (TerminalView, NSWindow) {
        var settings = Settings.standard
        settings.shell = folder.appending(path: "ssh").path
        settings.tmuxTabs.reconnect = mode
        let view = TerminalView(settings: settings, environment: ["FAKE_SSH": folder.path], command: "web1")
        view.watchConnection(host: "web1", mode: mode, schedule: schedule)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1600, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (view, window)
    }

    private func key(_ code: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }

    private func wait(
        _ done: () -> Bool, _ mark: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "no \(mark) in 30 s", sourceLocation: sourceLocation)
    }

    private func text(_ view: TerminalView) -> String { view.screen.lines.joined(separator: "\n") }

    @Test func returnRunsTheSameCommandAgainInTheSameTab() async throws {
        let folder = try fakeSSH(["printf 'first:%s' \"$2\"; exit 255", "printf 'again:%s' \"$2\"; read line"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let (view, window) = view(folder, mode: .ask)
        defer {
            view.hangUp()
            window.close()
        }
        var title = ""
        var closed = false
        view.onTitle = { title = $0 }
        view.onExit = { closed = true }
        let first = try #require(view.pid)

        try await wait({ view.connection == "lost" }, "lost connection")
        #expect(text(view).contains("first:web1"))
        // The run ends at once, but a runner held up for 10 s makes it one
        // that reached the host (`Reconnect.reached`), so either wording
        // is right; `ReconnectTests` pin the rule with given times.
        let waiting = try #require(view.reconnect.watch?.message(at: ProcessInfo.processInfo.systemUptime))
        #expect(
            waiting.hasPrefix("[Elabrava] Could not connect to web1 (exit 255).")
                || waiting.hasPrefix("[Elabrava] Connection to web1 lost (exit 255)."), "\(waiting)")
        #expect(waiting.contains("Return: connect again"))
        #expect(text(view).contains(waiting))
        #expect(title == "⚠︎ web1")
        #expect(view.pid == nil)
        #expect(!closed)

        // Another key goes nowhere; Return connects again.
        view.keyDown(with: key(0x00, "a"))
        #expect(view.connection == "lost")
        view.keyDown(with: key(0x24, "\r"))
        try await wait({ text(view).contains("again:web1") }, "second run")
        #expect(view.connection == "connected")
        #expect(title == "web1")
        let second = try #require(view.pid)
        #expect(second != first)
        // The history stays above the new run.
        let lines = text(view)
        let order = ["first:web1", waiting, "Connecting to web1 again…", "again:web1"].map {
            lines.range(of: $0)?.lowerBound
        }
        #expect(order.allSatisfy { $0 != nil })
        #expect(order.compactMap(\.self) == order.compactMap(\.self).sorted())
        #expect(!closed)
    }

    @Test func escapeClosesAndAnotherExitClosesAtOnce() async throws {
        let folder = try fakeSSH(["exit 255"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let (view, window) = view(folder, mode: .ask)
        defer {
            view.hangUp()
            window.close()
        }
        var closed = false
        view.onExit = { closed = true }
        try await wait({ view.connection == "lost" }, "lost connection")
        // ⌘ keys stay the menus'.
        view.keyDown(with: key(0x0D, "w", modifiers: .command))
        #expect(!closed)
        view.keyDown(with: key(0x35, "\u{1b}"))
        #expect(closed)
        #expect(view.connection == "closed")

        let done = try fakeSSH(["exit 0"])
        defer { try? FileManager.default.removeItem(at: done) }
        let (ended, other) = self.view(done, mode: .ask)
        defer { other.close() }
        var endedClosed = false
        ended.onExit = { endedClosed = true }
        try await wait({ endedClosed }, "the tab's close")
        #expect(ended.connection == "closed")
    }

    @Test func autoConnectsAgainWhenTheNetworkReturns() async throws {
        let folder = try fakeSSH(["exit 255", "printf 'back'; read line"])
        defer { try? FileManager.default.removeItem(at: folder) }
        // A first wait of a minute: the timer must not connect before the
        // test, which can be held up on the shared main thread, sees the wait.
        let (view, window) = view(folder, mode: .auto, schedule: [60])
        defer {
            view.hangUp()
            window.close()
        }
        var title = ""
        view.onTitle = { title = $0 }
        try await wait({ view.connection == "reconnecting" }, "retry")
        #expect(title == "↻ web1")
        #expect(text(view).contains("Reconnecting in "), "\(text(view))")
        view.connectionReturned()
        try await wait({ text(view).contains("back") }, "second run")
        #expect(view.connection == "connected")
    }
}
