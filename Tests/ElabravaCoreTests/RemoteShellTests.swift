import Foundation
import Testing

@testable import ElabravaCore

/// A folder on another host (`ShellFolder`): kept with its host, shown as
/// `host:path`, and never a folder of this Mac.
@Suite struct ShellFolderTests {
    func folder(_ report: String) -> ShellFolder? { ShellIntegration.shellFolder(fromReport: report, hostName: "mac.local") }

    @Test func aFolderOnAnotherHostKeepsItsHost() {
        #expect(folder("file://web1/var/log") == ShellFolder(host: "web1", path: "/var/log"))
        #expect(folder("kitty-shell-cwd://web1/a b") == ShellFolder(host: "web1", path: "/a b"))
        #expect(folder("file://db%2D1.example/srv/%C3%A9") == ShellFolder(host: "db-1.example", path: "/srv/é"))
        #expect(folder("file://web1/var/log")?.local == nil)
        #expect(folder("file://web1/var/log")?.shown == "web1:/var/log")
        // A host is text from any server: no control or direction characters.
        #expect(folder("file://we%1B%5Bb1%E2%80%AE/x")?.host == "we [b1")
        #expect(folder("file://%07/x")?.host == "?")
    }

    @Test func aFolderOnThisMacHasNoHost() {
        for report in ["file://mac.local/tmp", "file:///tmp", "file://LOCALHOST/tmp", "/tmp"] {
            #expect(folder(report) == ShellFolder(path: "/tmp"), "\(report)")
            #expect(folder(report)?.local == "/tmp")
            #expect(folder(report)?.shown == "/tmp")
        }
        // tmux sends an empty report for a pane that has none.
        #expect(folder("") == nil)
        #expect(folder("file://web1") == nil)
        #expect(folder("file://web1/%") == nil)
    }

    @Test func theTerminalKeepsTheHostOfTheLastReport() {
        let terminal = Terminal(columns: 40, rows: 5)
        terminal.write("\u{1b}]7;file://localhost/tmp\u{07}")
        #expect(terminal.folder == "/tmp")
        terminal.write("\u{1b}]7;file://web1/var/log\u{07}")
        #expect(terminal.shellFolder == ShellFolder(host: "web1", path: "/var/log"))
        #expect(terminal.folder == nil)
        terminal.write("\u{1b}]7;\u{07}")
        #expect(terminal.shellFolder == nil)
    }

    @Test func aServersTitleGoesWhenTheShellIsBackOnThisMac() {
        let terminal = Terminal(columns: 40, rows: 5)
        var titles: [String] = []
        terminal.onTitle = { titles.append($0) }
        terminal.write("\u{1b}]7;file://web1/var/log\u{07}\u{1b}]2;web1: tail\u{07}")
        #expect(terminal.title == "web1: tail")
        // ssh ended: the local zsh reports its folder at its prompt.
        terminal.write("\u{1b}]7;file://localhost/tmp\u{07}")
        #expect(terminal.title == "")
        #expect(titles.last == "")
        terminal.write("\u{1b}]2;vim\u{07}")
        #expect(terminal.title == "vim")

        // tmux, to a local pane: its title, then its folder. It stays.
        terminal.write("\u{1b}]2;web1:~\u{07}\u{1b}]7;file://web1/root\u{07}")
        terminal.write("\u{1b}]0;mac : Main\u{07}\u{1b}]7;file:///tmp\u{07}")
        #expect(terminal.title == "mac : Main")
    }

    @Test func aCommandOnAnotherHostNamesIt() {
        let terminal = Terminal(columns: 40, rows: 5)
        let log = CommandLog()
        terminal.onPrompt = { log.record($0, in: terminal, at: 0) }
        terminal.write("\u{1b}]7;file://web1/srv\u{07}\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\r\n")
        terminal.write("\u{1b}]133;C;cmdline_url=ls\u{07}a\r\n\u{1b}]133;D;0\u{07}")
        #expect(log.commands.map(\.folder) == ["web1:/srv"])
    }
}

/// The script for a server (`Support/shell-integration/remote/elabrava.sh`),
/// sourced by bash and zsh on a pseudo terminal with a synthetic home folder
/// and a host name of its own: the terminal hears the server's folder, the
/// prompts and, where the shell can say them, the commands.
@MainActor
@Suite(.serialized) struct RemoteShellScriptTests {
    nonisolated static let script = ShellIntegrationTests.folder.appending(path: "remote/elabrava.sh")

    /// A bash that has PS0 (4.4 and later), when the Mac has one.
    nonisolated static let newBash = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    struct Shell {
        let terminal: Terminal
        let pty: Pty
        let steps: () -> [Terminal.PromptEvent]
        let titles: () -> [String]
        let home: URL
    }

    /// `shell` with a startup file that sets a prompt, then sources the
    /// script, with `ELABRAVA_HOST` set and `environment` on top (an empty
    /// value removes a variable).
    func start(_ shell: String, environment more: [String: String] = [:]) throws -> Shell {
        let home = FileManager.default.temporaryDirectory.appending(path: "elabrava-remote-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let zsh = (shell as NSString).lastPathComponent == "zsh"
        let startup = (zsh ? "PS1='srv%# '\n" : "PS1='srv\\$ '\n") + ". '\(Self.script.path)'\n"
        try startup.write(to: home.appending(path: zsh ? ".zshrc" : ".bashrc"), atomically: true, encoding: .utf8)
        let environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test", "ELABRAVA_HOST": "web1"]
            .merging(more) { $1 }.filter { !$0.value.isEmpty }
        let arguments = zsh ? ["-i"] : ["--noprofile", "--rcfile", home.appending(path: ".bashrc").path, "-i"]
        let terminal = Terminal(columns: 120, rows: 10)
        nonisolated(unsafe) var steps: [Terminal.PromptEvent] = []
        terminal.onPrompt = { steps.append($0) }
        nonisolated(unsafe) var titles: [String] = []
        terminal.onTitle = { titles.append($0) }
        let pty = try Pty(
            command: shell, arguments: arguments, environment: environment, directory: home.path, columns: 120, rows: 10,
            login: false, onOutput: { terminal.write($0) }, onExit: {})
        return Shell(terminal: terminal, pty: pty, steps: { steps }, titles: { titles }, home: home)
    }

    func wait(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "the wait ended after 30 s", sourceLocation: sourceLocation)
    }

    /// cd, a command that fails and an empty line: the folder is the
    /// server's, never this Mac's, and each command has its C and D.
    func reportsCommands(_ shell: String) async throws {
        let started = try start(shell)
        defer {
            started.pty.terminate()
            try? FileManager.default.removeItem(at: started.home)
        }
        try await wait { started.terminal.shellFolder?.host == "web1" }
        started.pty.write(Data("cd /tmp\r".utf8))
        try await wait { started.terminal.shellFolder == ShellFolder(host: "web1", path: "/tmp") }
        #expect(started.terminal.folder == nil)
        #expect(started.terminal.title == "web1:/tmp")
        started.pty.write(Data("\rfalse\r".utf8))
        try await wait { started.steps().contains(.commandEnd(exitCode: 1)) }
        #expect(
            started.steps().filter { if case .commandStart = $0 { true } else { false } } == [
                .commandStart("cd /tmp"), .commandStart("false"),
            ])
        #expect(
            started.steps().filter { if case .commandEnd = $0 { true } else { false } } == [
                .commandEnd(exitCode: 0), .commandEnd(exitCode: 1),
            ])
        // The person's prompt shows, with the marks around it.
        #expect(started.terminal.screen().lines.contains { $0.hasPrefix("srv") && $0.hasSuffix(" false") })
    }

    @Test(.enabled(if: newBash != nil)) func bashReportsTheServersFolderAndItsCommands() async throws {
        try await reportsCommands(try #require(Self.newBash))
    }

    @Test func zshReportsTheServersFolderAndItsCommands() async throws {
        try await reportsCommands("/bin/zsh")
    }

    /// A command that bash keeps out of its history (a leading space with
    /// HISTCONTROL=ignorespace, or `set +o history`) has a C without its
    /// line, never the line before it; the title names only the program,
    /// never its arguments or the variables before it.
    @Test(.enabled(if: newBash != nil)) func bashSendsNoLineItDidNotKeep() async throws {
        let started = try start(try #require(Self.newBash), environment: ["HISTCONTROL": "ignoreboth"])
        defer {
            started.pty.terminate()
            try? FileManager.default.removeItem(at: started.home)
        }
        try await wait { started.terminal.shellFolder?.host == "web1" }
        started.pty.write(Data("false\r".utf8))
        try await wait { started.steps().contains(.commandEnd(exitCode: 1)) }
        started.pty.write(Data(" PASS=secret true --password=secret\r".utf8))
        try await wait { started.steps().filter { if case .commandEnd = $0 { true } else { false } }.count == 2 }
        started.pty.write(Data("set +o history\rtrue x\r".utf8))
        try await wait { started.steps().filter { if case .commandEnd = $0 { true } else { false } }.count == 4 }
        #expect(
            started.steps().filter { if case .commandStart = $0 { true } else { false } } == [
                .commandStart("false"), .commandStart(""), .commandStart("set +o history"), .commandStart(""),
            ])
        #expect(started.titles().contains("web1: false"))
        #expect(!started.titles().contains { $0.contains("secret") })
    }

    /// A folder's name in UTF-8, with a space and a pipe, comes whole: each
    /// byte is encoded, in every shell (bash 3.2 gave a byte from 0x80 up
    /// as a negative number).
    @Test func aFolderBeyondASCIIArrivesWhole() async throws {
        for shell in ["/bin/zsh", "/bin/bash", Self.newBash].compactMap(\.self) {
            let started = try start(shell, environment: ["LANG": "en_US.UTF-8"])
            defer {
                started.pty.terminate()
                try? FileManager.default.removeItem(at: started.home)
            }
            let folder = started.home.appending(path: "é b|c").path
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try await wait { started.terminal.shellFolder?.host == "web1" }
            started.pty.write(Data("cd 'é b|c'\r".utf8))
            try await wait { started.terminal.shellFolder?.path.hasSuffix("c") == true }
            // The shell's $PWD has /private before the temporary folder.
            #expect(started.terminal.shellFolder?.path.hasSuffix("/\(started.home.lastPathComponent)/é b|c") == true, "\(shell)")
        }
    }

    /// A server that calls itself localhost names the address ssh reached,
    /// and with no ssh in the environment a name that is never this Mac's.
    @Test func aServerCalledLocalhostIsNeverThisMac() async throws {
        let ssh = ["ELABRAVA_HOST": "", "HOST": "localhost", "SSH_CONNECTION": "10.0.0.1 50000 10.0.0.2 22"]
        for (environment, host) in [(ssh, "10.0.0.2"), (ssh.merging(["SSH_CONNECTION": ""]) { $1 }, "localhost.remote")] {
            let started = try start("/bin/bash", environment: environment)
            defer {
                started.pty.terminate()
                try? FileManager.default.removeItem(at: started.home)
            }
            try await wait { started.terminal.shellFolder != nil }
            #expect(started.terminal.shellFolder?.host == host)
            #expect(started.terminal.folder == nil)
        }
    }

    /// What `elabrava_status` with `arguments` writes, in an interactive
    /// `shell` that sourced the script, with no terminal: its standard
    /// output, its standard error and its status.
    nonisolated func status(
        _ shell: String, _ arguments: [String], environment more: [String: String] = [:]
    ) throws -> (output: String, error: String, status: Int32) {
        let home = FileManager.default.temporaryDirectory.appending(path: "elabrava-status-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let zsh = (shell as NSString).lastPathComponent == "zsh"
        let process = Process()
        process.executableURL = URL(filePath: shell)
        process.arguments =
            (zsh ? ["-f", "-i"] : ["--norc", "--noprofile", "-i"])
            + ["-c", #". "$0"; elabrava_status "$@""#, Self.script.path] + arguments
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TERM": "xterm-256color"]
            .merging(more) { $1 }
        process.currentDirectoryURL = home
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let written = output.fileHandleForReading.readDataToEndOfFile()
        let said = error.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: written, as: UTF8.self), String(decoding: said, as: UTF8.self), process.terminationStatus)
    }

    /// The program status reports a terminal reads from `bytes`.
    func reports(_ bytes: String) -> [AgentReport] {
        let terminal = Terminal(columns: 40, rows: 5)
        var reports: [AgentReport] = []
        terminal.onAgentStatus = { reports.append($0) }
        terminal.write(bytes)
        return reports
    }

    nonisolated static let shells = ["/bin/zsh", "/bin/bash", newBash].compactMap(\.self)

    /// A plain report: the keys in a fixed order, the title in base64 with
    /// its tab as a space.
    @Test(arguments: shells) func aStatusReportIsOSC7501(_ shell: String) throws {
        let result = try status(shell, ["working", "app=cargo", "progress=40", "title=Build\tall", "id=build/test"])
        #expect(result.status == 0)
        #expect(result.output == "\u{1b}]7501;state=working:progress=40:id=build/test:app=cargo:title=QnVpbGQgYWxs\u{07}")
        #expect(reports(result.output).map(\.title) == ["Build all"])
    }

    /// Inside tmux with a pane: OSC 7502 names it, and both go in one
    /// passthrough.
    @Test(arguments: shells) func aStatusInTmuxNamesItsPane(_ shell: String) throws {
        let tmux = ["TMUX": "/tmp/tmux-501/default,1,0", "TMUX_PANE": "%3"]
        let result = try status(shell, ["done", "app=claude-code"], environment: tmux)
        #expect(result.status == 0)
        #expect(
            result.output
                == "\u{1b}Ptmux;\u{1b}\u{1b}]7502;pane=%3\u{07}\u{1b}\u{1b}]7501;state=done:app=claude-code\u{07}\u{1b}\\")
        // A pane that is not tmux's goes without OSC 7502.
        let odd = try status(shell, ["idle"], environment: ["TMUX_PANE": "%3;x"])
        #expect(odd.output == "\u{1b}]7501;state=idle\u{07}")
    }

    /// A Persian message goes as its UTF-8 bytes in base64, which the
    /// terminal reads back whole.
    @Test(arguments: shells) func aPersianMessageArrivesWhole(_ shell: String) throws {
        let result = try status(shell, ["blocked", "kind=question", "msg=تمام شد"])
        #expect(result.output == "\u{1b}]7501;state=blocked:kind=question:msg=2KrZhdin2YUg2LTYrw==\u{07}")
        #expect(reports(result.output).map(\.message) == ["تمام شد"])
    }

    /// A key, a state or a value the protocol does not have is refused with
    /// status 2 and a word on standard error, and nothing is written.
    @Test(arguments: shells) func aStatusRefusesWhatItDoesNotKnow(_ shell: String) throws {
        for arguments in [
            ["done", "foo=1"], ["sleeping"], ["blocked", "kind=nap"], ["working", "progress=101"], ["done", "id=a//b"], [],
        ] {
            let result = try status(shell, arguments)
            #expect(result.status == 2, "\(arguments)")
            #expect(result.output == "", "\(arguments)")
            #expect(result.error.contains("elabrava_status: "), "\(arguments)")
        }
        #expect(try status(shell, ["done", "foo=1"]).error.contains("unknown key in 'foo=1'"))
    }

    /// macOS's bash 3.2 has no PS0: the prompts and the folder, no commands.
    @Test func anOldBashReportsThePromptsAndTheFolder() async throws {
        let started = try start("/bin/bash")
        defer {
            started.pty.terminate()
            try? FileManager.default.removeItem(at: started.home)
        }
        started.pty.write(Data("cd /tmp\r".utf8))
        try await wait { started.terminal.shellFolder == ShellFolder(host: "web1", path: "/tmp") }
        try await wait { started.steps().filter { $0 == .promptStart }.count >= 2 }
        #expect(!started.steps().contains { if case .commandStart = $0 { true } else { false } })
    }
}
