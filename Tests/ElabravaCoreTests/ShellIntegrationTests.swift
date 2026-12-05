import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ShellIntegrationTests {
    /// The integration as the repository has it; `just app` copies it into the app.
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Support/shell-integration")

    @Test func aReportGivesItsFolder() {
        func folder(_ report: String) -> String? { ShellIntegration.folder(fromReport: report, hostName: "mac.local") }
        #expect(folder("file://mac.local/tmp") == "/tmp")
        #expect(folder("file:///Users/ela/a%20b/%C3%A9") == "/Users/ela/a b/é")
        #expect(folder("file://localhost/%D8%B3%D9%84%D8%A7%D9%85") == "/سلام")
        #expect(folder("kitty-shell-cwd://mac.local/a b") == "/a b")
        #expect(folder("/opt/x") == "/opt/x")
        #expect(folder("") == nil)
        #expect(folder("file://mac.local") == nil)
        #expect(folder("https://mac.local/x") == nil)
    }

    @Test func aFolderOnAnotherHostIsNoFolderHere() throws {
        // A shell over ssh reports the server's folder.
        #expect(ShellIntegration.folder(fromReport: "file://server/var/log", hostName: "mac.local") == nil)
        #expect(ShellIntegration.folder(fromReport: "kitty-shell-cwd://server/var/log", hostName: "mac.local") == nil)
        #expect(ShellIntegration.folder(fromReport: "file://server/var/log", hostName: nil) == nil)
        // zsh percent-encodes a host name that is more than letters and dots.
        let name = "Ela's MacBook"
        #expect(ShellIntegration.folder(fromReport: "file://Ela%27s%20MacBook/tmp", hostName: name) == "/tmp")
        // This Mac's own name, as zsh's $HOST has it.
        let own = try #require(ShellIntegration.localHostName)
        #expect(!own.isEmpty)
        #expect(ShellIntegration.folder(fromReport: "file://\(own)/tmp") == "/tmp")
    }

    @Test func zshGetsTheIntegrationsZDOTDIR() {
        let zsh = Self.folder.appending(path: "zsh").path
        let plain = ShellIntegration.environment(["HOME": "/h"], shell: "/bin/zsh", folder: Self.folder)
        #expect(plain["ZDOTDIR"] == zsh)
        #expect(plain[ShellIntegration.zdotdirVariable] == nil)
        // The person's own ZDOTDIR waits for the integration to put it back.
        let own = ShellIntegration.environment(["ZDOTDIR": "/h/.config/zsh"], shell: "/opt/homebrew/bin/zsh", folder: Self.folder)
        #expect(own["ZDOTDIR"] == zsh)
        #expect(own[ShellIntegration.zdotdirVariable] == "/h/.config/zsh")
        #expect(own[ShellIntegration.sshTerminfoVariable] == nil)
        let ssh = ShellIntegration.environment([:], shell: "/bin/zsh", folder: Self.folder, sshTerminfo: true)
        #expect(ssh[ShellIntegration.sshTerminfoVariable] == "1")
        // Another shell, or no integration in the app, is left alone.
        #expect(ShellIntegration.environment(["A": "1"], shell: "/bin/bash", folder: Self.folder) == ["A": "1"])
        #expect(ShellIntegration.environment(["A": "1"], shell: "/bin/zsh", folder: nil) == ["A": "1"])
        #expect(
            ShellIntegration.environment(["A": "1"], shell: "/bin/zsh", folder: URL(filePath: "/nowhere")) == ["A": "1"])
    }

    @Test func aCommandThatEndsSaysHowLongItRan() {
        var watch = CommandWatch()
        #expect(watch.ended(exitCode: 0, at: 5) == nil)
        watch.started("sleep 12", at: 100)
        let finished = watch.ended(exitCode: 0, at: 112.25)
        #expect(finished == CommandWatch.Finished(command: "sleep 12", exitCode: 0, seconds: 12.25))
        // A second D has no command.
        #expect(watch.ended(exitCode: 0, at: 113) == nil)
        #expect(finished?.title == "Command finished")
        #expect(finished?.body == "sleep 12\nExit status 0 after 12 s")
        #expect(CommandWatch.Finished(command: "make", exitCode: 2, seconds: 65).title == "Command failed")
        #expect(CommandWatch.Finished(command: "", exitCode: nil, seconds: 7300).body == "Ended after 2 h 1 min")
    }

    @Test func aLongCommandLineIsCut() {
        let long = String(repeating: "a", count: 100) + "\nb"
        let body = CommandWatch.Finished(command: long, exitCode: 1, seconds: 3).body
        let first = body.split(separator: "\n").first ?? ""
        #expect(first.count == CommandWatch.Finished.shownLength)
        #expect(first.hasSuffix("…"))
        #expect(CommandWatch.Finished(command: "a\nb", exitCode: 0, seconds: 1).body.hasPrefix("a b\n"))
        // The command line loses control and format characters.
        #expect(CommandWatch.Finished(command: "a\u{1b}b\u{202E}c", exitCode: 0, seconds: 1).body.hasPrefix("a bc\n"))
    }

    @Test func onlyALongCommandBehindNotifies() {
        let finished = CommandWatch.Finished(command: "sleep 12", exitCode: 0, seconds: 12)
        #expect(finished.notifies(after: 10, inFront: false))
        #expect(!finished.notifies(after: 10, inFront: true))
        #expect(!finished.notifies(after: 12, inFront: false))
        #expect(!finished.notifies(after: 0, inFront: false))
    }

    @Test func theQuickTerminalWithTheKeysGetsNoNoticeOfItsCommand() {
        let finished = CommandWatch.Finished(command: "sleep 12", exitCode: 0, seconds: 12)
        // The panel has the keys while another app stays active: in front.
        let panel = BellWatch.inFront(
            appActive: false, windowKey: true, miniaturized: false, takesKeysWithoutActivating: true)
        #expect(!finished.notifies(after: 10, inFront: panel))
        // A window of the inactive app is behind.
        let window = BellWatch.inFront(
            appActive: false, windowKey: true, miniaturized: false, takesKeysWithoutActivating: false)
        #expect(finished.notifies(after: 10, inFront: window))
    }

    @Test func theSettingsHaveTheirSection() {
        #expect(Settings.defaults.shellIntegration)
        #expect(Settings.defaults.notifyAfter == 10)
        let own = Settings(config: ConfigFile(text: "[shell_integration]\nenabled = false\nnotify_after = 2.5\n"))
        #expect(!own.shellIntegration)
        #expect(own.notifyAfter == 2.5)
        let broken = Settings(config: ConfigFile(text: "[shell_integration]\nnotify_after = -1\n"))
        #expect(broken.notifyAfter == 10)
        #expect(broken.refused == ["shell_integration.notify_after"])
        #expect(!Settings.defaults.sshTerminfo)
        #expect(Settings(config: ConfigFile(text: "[shell_integration]\nssh_terminfo = true\n")).sshTerminfo)
    }
}

@Suite struct TerminalShellTests {
    @Test func theTerminalReportsEachStepOfACommand() {
        let terminal = Terminal(columns: 40, rows: 5)
        var steps: [Terminal.PromptEvent] = []
        terminal.onPrompt = { steps.append($0) }
        terminal.write("\u{1b}]133;A\u{07}% \u{1b}]133;B\u{07}")
        terminal.write("\u{1b}]133;C;cmdline_url=sleep%2012%20%C3%A9\u{07}\r\n")
        terminal.write("\u{1b}]133;D;3\u{07}\u{1b}]133;D\u{07}")
        #expect(
            steps == [
                .promptStart, .inputStart, .commandStart("sleep 12 é"), .commandEnd(exitCode: 3), .commandEnd(exitCode: nil),
            ])
    }

    @Test func theTerminalKeepsTheShellsFolder() {
        let terminal = Terminal(columns: 40, rows: 5)
        var reported: [String?] = []
        terminal.onFolder = { reported.append($0) }
        #expect(terminal.folder == nil)
        terminal.write("\u{1b}]7;file://localhost/tmp/a%20b\u{07}")
        #expect(terminal.folder == "/tmp/a b")
        #expect(reported == ["/tmp/a b"])
    }

    @Test func theViewportGoesFromPromptToPrompt() {
        let terminal = Terminal(columns: 20, rows: 4)
        for command in 1...3 {
            terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}cmd\(command)\r\n\u{1b}]133;C\u{07}")
            for line in 1...6 { terminal.write("out\(command).\(line)\r\n") }
            terminal.write("\u{1b}]133;D;0\u{07}")
        }
        terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        #expect(terminal.isAtBottom)
        #expect(terminal.scroll(prompts: -1))
        #expect(terminal.screen().lines.first == "$ cmd3")
        terminal.scroll(prompts: -1)
        #expect(terminal.screen().lines.first == "$ cmd2")
        terminal.scroll(prompts: 1)
        #expect(terminal.screen().lines.first == "$ cmd3")
        // The alternate screen has no prompts to go to.
        terminal.write("\u{1b}[?1049h")
        #expect(!terminal.scroll(prompts: -1))
    }
}

/// zsh with the integration, on a pseudo terminal, with a home folder of
/// synthetic startup files: the person's files run, in zsh's order, and the
/// terminal hears the folder and the commands.
@MainActor
@Suite(.serialized) struct ZshIntegrationTests {
    /// A home folder whose startup files say that they ran.
    static func home(zdotdir: String?) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "elabrava-zsh-\(UUID().uuidString)")
        let dot = zdotdir.map { home.appending(path: $0) } ?? home
        try FileManager.default.createDirectory(at: dot, withIntermediateDirectories: true)
        for name in [".zshenv", ".zprofile", ".zshrc", ".zlogin"] {
            var text = "print -rn -- \"\(name)=${ZDOTDIR-unset};\" >> \"$HOME/ran\"\n"
            if name == ".zshrc" { text += "PS1='mine%# '\n" }
            try text.write(to: dot.appending(path: name), atomically: true, encoding: .utf8)
        }
        return home
    }

    func start(home: URL, zdotdir: String?) throws -> (Terminal, Pty, () -> [Terminal.PromptEvent]) {
        var environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test"]
        if let zdotdir { environment["ZDOTDIR"] = home.appending(path: zdotdir).path }
        environment = ShellIntegration.environment(environment, shell: "/bin/zsh", folder: ShellIntegrationTests.folder)
        let terminal = Terminal(columns: 200, rows: 10)
        nonisolated(unsafe) var steps: [Terminal.PromptEvent] = []
        terminal.onPrompt = { steps.append($0) }
        let pty = try Pty(
            command: "/bin/zsh", environment: environment, directory: home.path, columns: 200, rows: 10,
            onOutput: { terminal.write($0) }, onExit: {})
        return (terminal, pty, { steps })
    }

    /// The path with its links followed: zsh says /private/var where Foundation says /var.
    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Waits up to 30 s: zsh is a login shell here, and a busy CI runner
    /// took seconds to start one (2026-12-04).
    func wait(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "the wait ended after 30 s", sourceLocation: sourceLocation)
    }

    @Test(arguments: [nil, ".config/zsh"])
    func thePersonsFilesRunAndTheHooksReport(zdotdir: String?) async throws {
        let home = try Self.home(zdotdir: zdotdir)
        defer { try? FileManager.default.removeItem(at: home) }
        let (terminal, pty, steps) = try start(home: home, zdotdir: zdotdir)
        defer { pty.terminate() }
        let own = zdotdir.map { home.appending(path: $0).path } ?? "unset"

        try await wait { terminal.folder != nil }
        #expect(terminal.folder.map(Self.real) == Self.real(home.path))
        let ran = try String(contentsOf: home.appending(path: "ran"), encoding: .utf8)
        #expect(ran == [".zshenv", ".zprofile", ".zshrc", ".zlogin"].map { "\($0)=\(own);" }.joined())

        // The person's ZDOTDIR is back, the integration's variable is gone,
        // and the person's prompt shows.
        pty.write(Data("cd /tmp; print -r -- \"z=${ZDOTDIR-unset} e=${ELABRAVA_ZSH_ZDOTDIR-gone}\"; false\r".utf8))
        // D comes from precmd and the next A from PS1, which zle draws after
        // it, maybe in a later read: wait for both.
        try await wait {
            steps().contains(.commandEnd(exitCode: 1)) && steps().filter { $0 == .promptStart }.count >= 2
        }
        #expect(terminal.folder == "/tmp")
        #expect(terminal.screen().lines.contains("z=\(own) e=gone"))
        #expect(terminal.screen().lines.contains { $0.hasPrefix("mine% ") })
        #expect(
            steps().contains(.commandStart("cd /tmp; print -r -- \"z=${ZDOTDIR-unset} e=${ELABRAVA_ZSH_ZDOTDIR-gone}\"; false")))
        #expect(steps().filter { $0 == .promptStart }.count >= 2)
    }
}

extension ZshIntegrationTests {
    /// The integration's marks give the log one command per line typed,
    /// with its output and its exit status.
    @Test func zshGivesTheLogEachCommandAndItsOutput() async throws {
        let home = try Self.home(zdotdir: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        let (terminal, pty, _) = try start(home: home, zdotdir: nil)
        defer { pty.terminate() }
        let log = CommandLog()
        terminal.onPrompt = { log.record($0, in: terminal, at: 0) }
        try await wait { terminal.folder != nil }
        pty.write(Data("print one; print two\r".utf8))
        try await wait { log.count == 1 }
        pty.write(Data("print -r -- سلام; false\r".utf8))
        try await wait { log.count == 2 }
        #expect(log.commands.map(\.command) == ["print -r -- سلام; false", "print one; print two"])
        #expect(log.command(1, in: terminal)?.output == "one\ntwo")
        #expect(log.command(0, in: terminal)?.output == "سلام")
        #expect(log.command(0, in: terminal)?.exitCode == 1)
    }
}

extension ZshIntegrationTests {
    /// An ssh that says what it was given: `-G` prints a host's settings,
    /// the install (`-T`) keeps the entry it reads, and a session writes
    /// its TERM and arguments to `log`. On notic.test the install fails
    /// on the host (1); down.test cannot be reached (255).
    static func fakeSSH(in home: URL) throws {
        let bin = home.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = """
            #!/bin/sh
            host=example.test
            case "$*" in *notic.test*) host=notic.test rc=1 ;; *down.test*) host=down.test rc=255 ;; esac
            if [ "$1" = -G ]; then printf 'user tester\\nhostname %s\\nport 22\\nsessiontype default\\nrequesttty auto\\n' $host; exit 0; fi
            for a in "$@"; do [ "$a" = -T ] && { cat > "$HOME/sent"; echo "install $host" >> "$HOME/log"; exit ${rc:-0}; }; done
            echo "TERM=$TERM $*" >> "$HOME/log"

            """
        try script.write(to: bin.appending(path: "ssh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appending(path: "ssh").path)
    }

    /// zsh with TERM=xterm-elabrava and the fake ssh first in its path (set
    /// at the prompt: a login shell's path_helper puts /usr/bin first); the
    /// log after `commands` and a last line with TERM.
    func ssh(_ commands: [String], sshTerminfo: Bool, state: String = "state") async throws -> (log: [String], home: URL) {
        let home = try Self.home(zdotdir: nil)
        try Self.fakeSSH(in: home)
        let folder = try #require(CompiledTerminfo.folder)
        var environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test",
            "ELABRAVA_STATE": home.appending(path: state).path,
        ]
        environment = ShellIntegration.environment(
            environment, shell: "/bin/zsh", folder: ShellIntegrationTests.folder, sshTerminfo: sshTerminfo)
        let terminal = Terminal(columns: 200, rows: 10)
        let pty = try Pty(
            command: "/bin/zsh", environment: environment, directory: home.path, columns: 200, rows: 10, terminfo: folder,
            onOutput: { terminal.write($0) }, onExit: {})
        defer { pty.terminate() }
        try await wait { terminal.folder != nil }
        let last = "print -r -- \"TERM=$TERM var=${ELABRAVA_SSH_TERMINFO-gone}\" >> log"
        pty.write(Data((["path=(~/bin $path)"] + commands + [last]).map { $0 + "\r" }.joined().utf8))
        let log = home.appending(path: "log")
        func lines() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        try await wait { lines().last?.hasPrefix("TERM=xterm-elabrava var=") == true }
        return (lines(), home)
    }

    @Test func sshGivesTheHostXterm256colorByDefault() async throws {
        let (log, home) = try await ssh(["ssh example.test", "ssh -p 2222 example.test uname"], sshTerminfo: false)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(
            log == [
                "TERM=xterm-256color example.test", "TERM=xterm-256color -p 2222 example.test uname",
                "TERM=xterm-elabrava var=gone",
            ])
    }

    @Test func sshInstallsTheEntryOnceWhenTheSettingAsks() async throws {
        let commands = ["ssh example.test", "ssh example.test", "ssh example.test uname", "ssh -N example.test"]
        let (log, home) = try await ssh(commands, sshTerminfo: true)
        defer { try? FileManager.default.removeItem(at: home) }
        // Once per host; a command or -N opens no terminal, so no install
        // and xterm-256color.
        #expect(
            log == [
                "install example.test", "TERM=xterm-elabrava example.test", "TERM=xterm-elabrava example.test",
                "TERM=xterm-256color example.test uname", "TERM=xterm-256color -N example.test",
                "TERM=xterm-elabrava var=gone",
            ])
        let sent = try String(contentsOf: home.appending(path: "sent"), encoding: .utf8)
        #expect(sent.contains("xterm-elabrava|elabrava|Elabrava terminal emulator,"))
        let cache = try String(contentsOf: home.appending(path: "state/ssh-terminfo"), encoding: .utf8)
        #expect(cache == "tester@example.test:22\n")
    }

    @Test func sshTriesAFailedInstallOnlyWhenTheHostWasNotReached() async throws {
        let commands = ["ssh notic.test", "ssh notic.test", "ssh down.test", "ssh down.test"]
        let (log, home) = try await ssh(commands, sshTerminfo: true)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(
            log == [
                "install notic.test", "TERM=xterm-256color notic.test", "TERM=xterm-256color notic.test",
                "install down.test", "TERM=xterm-256color down.test", "install down.test", "TERM=xterm-256color down.test",
                "TERM=xterm-elabrava var=gone",
            ])
        let cache = try String(contentsOf: home.appending(path: "state/ssh-terminfo"), encoding: .utf8)
        #expect(cache == "tester@notic.test:22 no\n")
    }

    /// The state folder the integration makes, and each folder above it,
    /// is the user's only.
    @Test func theStateFolderIsTheUsersOnly() async throws {
        let (_, home) = try await ssh(["ssh example.test"], sshTerminfo: true, state: "xdg/elabrava")
        defer { try? FileManager.default.removeItem(at: home) }
        func mode(_ path: String) throws -> Int {
            try #require(FileManager.default.attributesOfItem(atPath: home.appending(path: path).path)[.posixPermissions] as? Int)
        }
        #expect(FileManager.default.fileExists(atPath: home.appending(path: "xdg/elabrava/ssh-terminfo").path))
        #expect(try mode("xdg") == 0o700)
        #expect(try mode("xdg/elabrava") == 0o700)
    }

    @Test func sshWithATerminalOnlyUsesAnEntryAlreadyThere() async throws {
        let commands = ["ssh -t example.test", "ssh example.test", "ssh -t example.test top", "ssh -tt example.test"]
        let (log, home) = try await ssh(commands, sshTerminfo: true)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(
            log == [
                "TERM=xterm-256color -t example.test", "install example.test", "TERM=xterm-elabrava example.test",
                "TERM=xterm-elabrava -t example.test top", "TERM=xterm-elabrava -tt example.test",
                "TERM=xterm-elabrava var=gone",
            ])
    }
}
