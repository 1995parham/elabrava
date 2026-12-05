import Foundation
import Testing

@testable import ElabravaCore

@MainActor
@Suite struct PtyTests {
    /// The one test outside the zsh integration with a login shell: it
    /// checks the login name.
    @Test func argumentsFollowTheProgramsName() async throws {
        var output = Data()
        var ended = false
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf '%s|%s' \"$0\" \"$ELABRAVA_TAB\""],
            environment: ["ELABRAVA_TAB": "7"], columns: 40, rows: 5,
            onOutput: { output.append($0) }, onExit: { ended = true })
        let deadline = Date.now + 30
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended)
        #expect(String(decoding: output, as: UTF8.self) == "-sh|7")
        pty.terminate()
    }

    /// Without `login`, the program has its plain name.
    @Test func aProgramThatIsNoLoginShellHasItsPlainName() async throws {
        var output = Data()
        var ended = false
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf '%s' \"$0\""], environment: [:], columns: 40, rows: 5,
            login: false, onOutput: { output.append($0) }, onExit: { ended = true })
        let deadline = Date.now + 30
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended)
        #expect(String(decoding: output, as: UTF8.self) == "sh")
        pty.terminate()
    }

    /// A pipe of the app's, open without close-on-exec, is not left open in
    /// the program: its reader sees the end when the app closes its write
    /// end, while the program still runs.
    @Test func theProgramKeepsNoDescriptorOfTheApps() async throws {
        var ends: [Int32] = [-1, -1]
        try #require(pipe(&ends) == 0)
        defer { close(ends[0]) }
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf ready; read line"], environment: [:], columns: 40,
            rows: 5, login: false, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        let deadline = Date.now + 30
        while !String(decoding: output, as: UTF8.self).contains("ready"), Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(String(decoding: output, as: UTF8.self).contains("ready"), "no ready in 30 s")
        close(ends[1])
        var poll = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0)
        // With the write end open in the program, a read would wait.
        try #require(Darwin.poll(&poll, 1, 5000) == 1, "the program keeps the pipe open")
        var byte: UInt8 = 0
        #expect(read(ends[0], &byte, 1) == 0)
    }

    /// A program that reads the pixels with `TIOCGWINSZ` at once (chafa,
    /// timg) gets them before the first resize.
    @Test func thePixelSizeIsSetFromTheStart() throws {
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "read line"], environment: [:], columns: 40, rows: 5, width: 720,
            height: 190, login: false, onOutput: { _ in }, onExit: {})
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
                rows: 5, login: false, onOutput: { output.append($0) }, onExit: { ended = true })
            let deadline = Date.now + 30
            while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(ended)
            #expect(!String(decoding: output, as: UTF8.self).contains("alive"), "SIG\(name)")
            pty.terminate()
        }
    }

    /// A program in the shell's own group, as a shell without job control
    /// runs it (the CI runner's shell makes no job group even with `set
    /// -m`, 2026-12-04): its group holds it while it runs and only the
    /// shell after it ends, which `ForegroundWatch` reads as the end. The
    /// program (`head`) waits for a line from the test, not for a time:
    /// other suites on the main actor kept this test from looking during
    /// the whole second of a `sleep 1` on the CI runner (2026-12-04).
    @Test func theProgramsGroupEmptiesWhenItEnds() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "printf start; head -n 1 >/dev/null; printf back; read line"],
            environment: [:], columns: 40, rows: 5, login: false, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        var watch = ForegroundWatch(shell: pty.pid)
        // Wait for the script's mark, then for `head` to be in the group.
        let deadline = Date.now + 30
        while !String(decoding: output, as: UTF8.self).contains("start"), Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(String(decoding: output, as: UTF8.self).contains("start"), "no start mark in 30 s")
        while ProcessGroup.members(pty.foregroundGroup ?? 0).allSatisfy({ $0 == pty.pid }), Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        watch.reported(foreground: pty.foregroundGroup)
        let group = try #require(watch.reporter)
        #expect(ProcessGroup.members(group).contains { $0 != pty.pid }, "\(Self.processes(pty, group))")
        var ended = watch.update(members: ProcessGroup.members(group))
        #expect(!ended)
        // The line ends `head`; the shell prints its mark after it is gone.
        pty.write(Data("go\n".utf8))
        while !String(decoding: output, as: UTF8.self).contains("back"), Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(String(decoding: output, as: UTF8.self).contains("back"), "no back mark in 30 s")
        #expect(ProcessGroup.members(group) == [pty.pid], "\(Self.processes(pty, group))")
        ended = watch.update(members: ProcessGroup.members(group))
        #expect(ended)
        pty.terminate()
        #expect(pty.foregroundGroup == nil)
    }

    /// What the kernel says of the pty's processes, for a failure's message.
    private static func processes(_ pty: Pty, _ group: pid_t) -> String {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "pid,ppid,pgid,tpgid,stat,comm", "-g", "\(getsid(pty.pid))"]
        let pipe = Pipe()
        ps.standardOutput = pipe
        try? ps.run()
        ps.waitUntilExit()
        let table = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let members = ProcessGroup.members(group)
        return "shell \(pty.pid), group \(group), members \(members), all \(ProcessGroup.members(0).count)\n\(table)"
    }

    /// `stty -echo` in the program shows on the master side: the shell then
    /// reads as a password prompt does, and `stty echo` ends it.
    @Test func theProgramsEchoShows() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "stty -echo; printf off; read line; stty echo; printf on; read line"],
            environment: [:], columns: 40, rows: 5, login: false, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        func waitFor(_ text: String) async throws {
            let deadline = Date.now + 30
            while !String(decoding: output, as: UTF8.self).contains(text), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(String(decoding: output, as: UTF8.self).contains(text), "no \(text) mark in 30 s")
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

    /// A size past what `winsize` holds is clamped, not a trap.
    @Test func aHugeSizeIsClamped() throws {
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "read line"], environment: [:], columns: 40, rows: 5, login: false,
            onOutput: { _ in }, onExit: {})
        defer { pty.terminate() }
        pty.resize(columns: 1 << 40, rows: 70_000, width: Int.max, height: -1)
        let size = pty.size()
        #expect(size.ws_col == 65535 && size.ws_row == 65535)
        #expect(size.ws_xpixel == 65535 && size.ws_ypixel == 0)
    }

    /// A program that is not an executable file (a bare name, which execve
    /// does not look up in `PATH`) is refused before the spawn, with a
    /// reason the tab can show.
    @Test func aProgramThatCannotRunIsRefused() {
        for command in ["elabrava-no-such-program", "/elabrava-no-such-program", "/etc/hosts"] {
            #expect(throws: Pty.Failure.self, "\(command)") {
                try Pty(
                    command: command, environment: [:], columns: 40, rows: 5, login: false, onOutput: { _ in },
                    onExit: {})
            }
        }
        let failure = Pty.Failure.notExecutable(path: "fish", errno: ENOENT)
        #expect(failure.description == "fish: No such file or directory (give the program's full path)")
    }

    /// A program that passes the check but cannot start (its interpreter
    /// is missing) says so on the terminal before the tab ends.
    @Test func aFailedStartSaysWhy() async throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-\(UUID().uuidString)")
        try "#!/elabrava-no-such-interpreter\n".write(to: script, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: script) }
        try #require(chmod(script.path, 0o755) == 0)
        var output = Data()
        var ended = false
        let pty = try Pty(
            command: script.path, environment: [:], columns: 200, rows: 5, login: false,
            onOutput: { output.append($0) }, onExit: { ended = true })
        defer { pty.terminate() }
        let deadline = Date.now + 30
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ended)
        let text = String(decoding: output, as: UTF8.self)
        #expect(text.hasPrefix("elabrava: cannot run \(script.path)\r"), "\(text.debugDescription)")
    }

    /// More input than the terminal's queue holds, to a program that does
    /// not read yet (stopped), does not hold the caller: the rest waits and
    /// goes in order once the program reads.
    @Test func aLargeWriteWaitsForTheProgram() async throws {
        var output = Data()
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "stty raw -echo; printf ready; kill -STOP $$; exec cat"],
            environment: [:], columns: 40, rows: 5, login: false, onOutput: { output.append($0) }, onExit: {})
        defer { pty.terminate() }
        let deadline = Date.now + 30
        while !String(decoding: output, as: UTF8.self).contains("ready"), Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(String(decoding: output, as: UTF8.self).contains("ready"), "no ready mark in 30 s")
        // Wait for the shell to stop, so that nothing reads.
        var info = siginfo_t()
        try #require(waitid(P_PID, id_t(pty.pid), &info, WSTOPPED | WNOWAIT) == 0)
        let first = Data((0..<1500).map { "first \($0)\n" }.joined().utf8)
        let second = Data((0..<1500).map { "second \($0)\n" }.joined().utf8)
        pty.write(first)
        pty.write(second)
        output = Data()
        kill(pty.pid, SIGCONT)
        let expected = first + second
        while output.count < expected.count, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(output.count >= expected.count, "\(output.count) of \(expected.count) bytes in 30 s")
        #expect(output == expected)
    }

    /// A closed tab's program is reaped once SIGHUP ends it: no zombie.
    @Test func terminateReapsTheProgram() async throws {
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "read line"], environment: [:], columns: 40, rows: 5, login: false,
            onOutput: { _ in }, onExit: {})
        pty.terminate()
        // `WNOWAIT` looks without reaping; ECHILD says the app reaped it.
        var info = siginfo_t()
        let deadline = Date.now + 30
        while waitid(P_PID, id_t(pty.pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(waitid(P_PID, id_t(pty.pid), &info, WEXITED | WNOHANG | WNOWAIT) == -1 && errno == ECHILD)
    }

    /// After the program's end of file the descriptor is closed, so nothing
    /// reads or writes a number the system may give to another file.
    @Test func theEndOfFileClosesTheTerminal() async throws {
        var ended = false
        let pty = try Pty(
            command: "/bin/sh", arguments: ["-c", "exit 0"], environment: [:], columns: 40, rows: 5, login: false,
            onOutput: { _ in }, onExit: { ended = true })
        defer { pty.terminate() }
        let deadline = Date.now + 30
        while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ended)
        #expect(pty.localModes == nil)
        #expect(pty.foregroundGroup == nil)
        #expect(pty.terminalName == nil)
    }

    /// After the end of file the program's exit status comes: its code,
    /// nil for a signal.
    @Test func theExitStatusComesAfterTheEnd() async throws {
        for (script, expected) in [("exit 255", Int32?(255)), ("exit 0", 0), ("exit 3", 3), ("kill -TERM $$", nil)] {
            var ended = false
            var status: Int32?? = .none
            let pty = try Pty(
                command: "/bin/sh", arguments: ["-c", script], environment: [:], columns: 40, rows: 5, login: false,
                onOutput: { _ in }, onExit: { ended = true })
            defer { pty.terminate() }
            let deadline = Date.now + 30
            while !ended, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(ended)
            pty.exitStatus { status = .some($0) }
            while status == nil, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            let given = try #require(status, "\(script)")
            #expect(given == expected, "\(script)")
        }
    }
}
