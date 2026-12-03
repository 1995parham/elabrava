import Foundation
import Testing

@testable import ElabravaCore

@MainActor
@Suite struct PtyTests {
    @Test func argumentsFollowTheProgramsName() async throws {
        var output = Data()
        var ended = false
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf '%s|%s' \"$0\" \"$ELABRAVA_TAB\""],
            environment: ["ELABRAVA_TAB": "7"], columns: 40, rows: 5,
            onOutput: { output.append($0) }, onExit: { ended = true })
        let deadline = Date.now + 5
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended)
        #expect(String(decoding: output, as: UTF8.self) == "-sh|7")
        pty.terminate()
    }

    /// A program that reads the pixels with `TIOCGWINSZ` at once (chafa,
    /// timg) gets them before the first resize.
    @Test func thePixelSizeIsSetFromTheStart() throws {
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "sleep 5"], environment: [:], columns: 40, rows: 5, width: 720,
            height: 190, onOutput: { _ in }, onExit: {})
        defer { pty.terminate() }
        let size = pty.size()
        #expect(size.ws_col == 40 && size.ws_row == 5)
        #expect(size.ws_xpixel == 720 && size.ws_ypixel == 190)
        pty.resize(columns: 50, rows: 6, width: 900, height: 228)
        #expect(pty.size().ws_xpixel == 900 && pty.size().ws_ypixel == 228)
    }

    /// The app ignores SIGTERM and SIGUSR1 to take them through a dispatch
    /// source; the shell must not inherit that.
    @Test func theShellDoesNotIgnoreWhatTheAppIgnores() async throws {
        let before = (signal(SIGTERM, SIG_IGN), signal(SIGUSR1, SIG_IGN))
        defer {
            signal(SIGTERM, before.0)
            signal(SIGUSR1, before.1)
        }
        for name in ["TERM", "USR1"] {
            var output = Data()
            var ended = false
            let pty = try Pty(
                command: "/bin/sh", arguments: ["-c", "kill -\(name) $$; printf alive"], environment: [:], columns: 40,
                rows: 5, onOutput: { output.append($0) }, onExit: { ended = true })
            let deadline = Date.now + 5
            while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(ended)
            #expect(!String(decoding: output, as: UTF8.self).contains("alive"), "SIG\(name)")
            pty.terminate()
        }
    }

    /// A job a shell with job control starts takes the terminal's
    /// foreground group, and the shell takes it back when the job ends:
    /// `ForegroundWatch` sees the program end. `set -m` turns job control
    /// on itself. The macOS 26 CI runner's shell made no job group even
    /// so (2026-12-04), so the test runs only on a Mac at a desk;
    /// `ForegroundWatchTests` covers the rule with sequences of groups.
    @Test(.disabled(if: ProcessInfo.processInfo.environment["CI"] != nil, "the CI runner's shell makes no job group"))
    func theForegroundGroupFollowsAJob() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-i", "-c", "set -m; sleep 0.5; printf back; read line"], environment: [:],
            columns: 40, rows: 5, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        var watch = ForegroundWatch(shell: pty.pid)
        var groups: [pid_t] = []
        var ended = false
        let deadline = Date.now + 5
        while !String(decoding: output, as: UTF8.self).contains("back"), Date.now < deadline {
            if let group = pty.foregroundGroup, groups.last != group { groups.append(group) }
            ended = watch.update(pty.foregroundGroup) || ended
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(groups.contains { $0 != pty.pid })
        #expect(pty.foregroundGroup == pty.pid)
        ended = watch.update(pty.foregroundGroup) || ended
        #expect(ended)
        pty.terminate()
        #expect(pty.foregroundGroup == nil)
    }

    /// `stty -echo` in the program shows on the master side: the shell then
    /// reads as a password prompt does, and `stty echo` ends it.
    @Test func theProgramsEchoShows() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "stty -echo; printf off; read line; stty echo; printf on; read line"],
            environment: [:], columns: 40, rows: 5, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        func waitFor(_ text: String) async throws {
            let deadline = Date.now + 5
            while !String(decoding: output, as: UTF8.self).contains(text), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await waitFor("off")
        let off = try #require(pty.localModes)
        #expect(SecureInput.isPasswordPrompt(localModes: off))
        pty.write(Data("\n".utf8))
        try await waitFor("on")
        let on = try #require(pty.localModes)
        #expect(!SecureInput.isPasswordPrompt(localModes: on))
        pty.terminate()
        #expect(pty.localModes == nil)
    }
}
