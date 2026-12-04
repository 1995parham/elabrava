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
        let home: URL
    }

    /// `shell` with a startup file that sets a prompt, then sources the
    /// script, with `ELABRAVA_HOST` set.
    func start(_ shell: String) throws -> Shell {
        let home = FileManager.default.temporaryDirectory.appending(path: "elabrava-remote-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let zsh = (shell as NSString).lastPathComponent == "zsh"
        let startup = (zsh ? "PS1='srv%# '\n" : "PS1='srv\\$ '\n") + ". '\(Self.script.path)'\n"
        try startup.write(to: home.appending(path: zsh ? ".zshrc" : ".bashrc"), atomically: true, encoding: .utf8)
        let environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test", "ELABRAVA_HOST": "web1"]
        let arguments = zsh ? ["-i"] : ["--noprofile", "--rcfile", home.appending(path: ".bashrc").path, "-i"]
        let terminal = Terminal(columns: 120, rows: 10)
        nonisolated(unsafe) var steps: [Terminal.PromptEvent] = []
        terminal.onPrompt = { steps.append($0) }
        let pty = try Pty(
            command: shell, arguments: arguments, environment: environment, directory: home.path, columns: 120, rows: 10,
            login: false, onOutput: { terminal.write($0) }, onExit: {})
        return Shell(terminal: terminal, pty: pty, steps: { steps }, home: home)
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
