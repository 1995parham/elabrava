import Foundation
import Testing

@testable import ElabravaCore

/// How bash and fish get the integration: the variables and the arguments.
@Suite struct BashFishLaunchTests {
    let folder = ShellIntegrationTests.folder

    @Test func bashReadsTheScriptInPOSIXModeOrAsItsRcfile() {
        let script = folder.appending(path: "bash/elabrava.bash").path
        let brew = ShellIntegration.environment(["HOME": "/h"], shell: "/opt/homebrew/bin/bash", folder: folder)
        #expect(brew["ENV"] == script)
        #expect(brew[ShellIntegration.bashVariable] == "posix")
        #expect(brew[ShellIntegration.bashEnvVariable] == nil)
        // POSIX mode's history file is ~/.sh_history: bash's own instead.
        #expect(brew["HISTFILE"] == "/h/.bash_history")
        #expect(brew[ShellIntegration.bashHistfileVariable] == "1")
        #expect(ShellIntegration.launch(command: nil, environment: brew) == .init(arguments: ["--posix"]))

        // Apple's bash ignores ENV in POSIX mode; a person's ENV and
        // HISTFILE wait and stay.
        let apple = ShellIntegration.environment(
            ["ENV": "/h/.shrc", "HISTFILE": "/h/hist"], shell: "/bin/bash", folder: folder, sshTerminfo: true)
        #expect(apple[ShellIntegration.bashVariable] == "rcfile")
        #expect(apple[ShellIntegration.bashEnvVariable] == "/h/.shrc")
        #expect(apple["HISTFILE"] == "/h/hist")
        #expect(apple[ShellIntegration.bashHistfileVariable] == nil)
        #expect(apple[ShellIntegration.sshTerminfoVariable] == "1")
        #expect(
            ShellIntegration.launch(command: nil, environment: apple)
                == .init(arguments: ["--rcfile", script], login: false))

        // ENV is expanded, so a path with a $ goes the other way.
        #expect(ShellIntegration.bashMode(shell: "/usr/local/bin/bash", script: "/a$b/elabrava.bash") == .rcfile)
        #expect(ShellIntegration.bashMode(shell: "/usr/local/bin/bash", script: "/a b/elabrava.bash") == .posix)
    }

    @Test func aCommandGetsNoBashOrFishIntegration() {
        for shell in ["/bin/bash", "/opt/homebrew/bin/fish"] {
            #expect(ShellIntegration.environment(["A": "1"], shell: shell, folder: folder, command: "make") == ["A": "1"])
        }
        // zsh keeps its ZDOTDIR for a command, as before.
        #expect(ShellIntegration.environment([:], shell: "/bin/zsh", folder: folder, command: "make")["ZDOTDIR"] != nil)
        #expect(ShellIntegration.launch(command: "make", environment: [:]) == .init(arguments: ["-c", "make"]))
        #expect(ShellIntegration.launch(command: nil, environment: [:]) == .init(arguments: []))
        #expect(ShellIntegration.environment(["A": "1"], shell: "/bin/bash", folder: URL(filePath: "/nowhere")) == ["A": "1"])
    }

    @Test func fishFindsTheFolderFirstInXDGDataDirs() {
        let none = ShellIntegration.environment([:], shell: "/opt/homebrew/bin/fish", folder: folder)
        #expect(none["XDG_DATA_DIRS"] == folder.path + ":/usr/local/share:/usr/share")
        #expect(none[ShellIntegration.fishDataDirsVariable] == "")
        let own = ShellIntegration.environment(["XDG_DATA_DIRS": "/opt/share"], shell: "fish", folder: folder)
        #expect(own["XDG_DATA_DIRS"] == folder.path + ":/opt/share")
        #expect(own[ShellIntegration.fishDataDirsVariable] == "/opt/share")
        #expect(ShellIntegration.launch(command: nil, environment: own) == .init(arguments: []))
    }
}

/// bash and fish with the integration, on a pseudo terminal, with a home
/// folder of synthetic startup files: the person's files run, their own
/// PROMPT_COMMAND stays, and the terminal hears the folder and the commands.
@MainActor
@Suite(.serialized) struct BashFishIntegrationTests {
    /// macOS's bash 3.2 and a newer bash when the Mac has one.
    nonisolated static let bashes = ["/bin/bash"] + [RemoteShellScriptTests.newBash].compactMap(\.self)
    nonisolated static let fish = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }
    /// Every bash, and fish when the Mac has it: CI may not.
    nonisolated static let shells = bashes + (fish.map { [$0] } ?? [])

    struct Shell {
        let terminal: Terminal
        let pty: Pty
        let steps: () -> [Terminal.PromptEvent]
        let home: URL

        func lines(_ name: String) -> [String] {
            ((try? String(contentsOf: home.appending(path: name), encoding: .utf8)) ?? "").split(separator: "\n")
                .map(String.init)
        }
    }

    /// A home folder whose startup files say that they ran. bash's login
    /// file sets a variable and a PROMPT_COMMAND of its own and reads
    /// .bashrc, which sets the prompt; fish's config.fish does the same.
    static func home() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "elabrava-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: ".config/fish"), withIntermediateDirectories: true)
        let files = [
            ".bash_profile": "echo profile >> ~/ran\nMINE=1\nPROMPT_COMMAND='echo pc >> ~/ran'\n. ~/.bashrc\n",
            ".bashrc": "echo rc >> ~/ran\nPS1='mine\\$ '\n",
            ".config/fish/config.fish":
                "echo config >> ~/ran\nset -g MINE 1\nfunction fish_prompt; echo -n 'mine> '; end\n",
        ]
        for (name, text) in files { try text.write(to: home.appending(path: name), atomically: true, encoding: .utf8) }
        return home
    }

    /// `shell` in `home`, with the integration unless `integration` is
    /// false, as a tab starts it.
    func start(_ shell: String, integration: Bool = true, sshTerminfo: Bool = false) throws -> Shell {
        let home = try Self.home()
        var environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test", "BASH_SILENCE_DEPRECATION_WARNING": "1",
            "ELABRAVA_STATE": home.appending(path: "state").path,
        ]
        if integration {
            environment = ShellIntegration.environment(
                environment, shell: shell, folder: ShellIntegrationTests.folder, sshTerminfo: sshTerminfo)
        }
        let launch = ShellIntegration.launch(command: nil, environment: environment)
        let terminal = Terminal(columns: 200, rows: 10)
        nonisolated(unsafe) var steps: [Terminal.PromptEvent] = []
        terminal.onPrompt = { steps.append($0) }
        let pty = try Pty(
            command: shell, arguments: launch.arguments, environment: environment, directory: home.path, columns: 200,
            rows: 10, login: launch.login, terminfo: CompiledTerminfo.folder, onOutput: { terminal.write($0) },
            onExit: {})
        // fish asks the terminal what it can do and waits for the answers.
        terminal.onReply = { [weak pty] in pty?.write($0) }
        return Shell(terminal: terminal, pty: pty, steps: { steps }, home: home)
    }

    func stop(_ shell: Shell) {
        shell.pty.terminate()
        try? FileManager.default.removeItem(at: shell.home)
    }

    /// Waits up to 30 s: the shell is a login shell here, and a busy CI
    /// runner takes seconds to start one.
    func wait(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "the wait ended after 30 s", sourceLocation: sourceLocation)
    }

    func ends(_ steps: [Terminal.PromptEvent]) -> [Terminal.PromptEvent] {
        steps.filter { if case .commandEnd = $0 { true } else { false } }
    }

    /// The person's files, a command with quotes, Persian and an exit
    /// status, and the folder after cd: the log has each command and its
    /// output, and the integration's variables are gone.
    func reports(_ path: String, ran: [String], variables: String) async throws {
        let shell = try start(path)
        defer { stop(shell) }
        try await wait { shell.terminal.folder != nil }
        #expect(shell.terminal.folder.map(ZshIntegrationTests.real) == ZshIntegrationTests.real(shell.home.path))
        #expect(Array(shell.lines("ran").prefix(ran.count)) == ran)

        let log = CommandLog()
        let record = shell.terminal.onPrompt
        shell.terminal.onPrompt = {
            record?($0)
            log.record($0, in: shell.terminal, at: 0)
        }
        shell.pty.write(Data("echo one; echo two\r".utf8))
        try await wait { log.count == 1 }
        let persian = "echo \"سلام\" 'q'; false"
        shell.pty.write(Data((persian + "\r").utf8))
        try await wait { log.count == 2 }
        #expect(log.commands.map(\.command) == [persian, "echo one; echo two"])
        #expect(log.command(1, in: shell.terminal)?.output == "one\ntwo")
        #expect(log.command(0, in: shell.terminal)?.output == "سلام q")
        #expect(log.command(0, in: shell.terminal)?.exitCode == 1)

        shell.pty.write(Data("cd /tmp\r\(variables)\r".utf8))
        try await wait { ends(shell.steps()).count == 4 && shell.terminal.screen().lines.contains("m=1 gone") }
        #expect(shell.terminal.folder == "/tmp")
        // The person's prompt shows, and their PROMPT_COMMAND still runs.
        #expect(shell.terminal.screen().lines.contains { $0.hasPrefix("mine") })
        if ran.first == "profile" { #expect(shell.lines("ran").filter { $0 == "pc" }.count >= 4) }
    }

    @Test(arguments: bashes) func bashRunsThePersonsFilesAndReports(path: String) async throws {
        let variables = "echo \"m=$MINE ${ENV-}${ELABRAVA_BASH_INJECT-}${ELABRAVA_SSH_TERMINFO-}gone\""
        try await reports(path, ran: ["profile", "rc", "pc"], variables: variables)
    }

    @Test(.enabled(if: fish != nil, "fish is not installed: brew install fish")) func fishRunsThePersonsFilesAndReports()
        async throws
    {
        // XDG_DATA_DIRS is gone again: the test gives none.
        let variables = "echo \"m=$MINE $XDG_DATA_DIRS$ELABRAVA_FISH_DATA_DIRS$ELABRAVA_SSH_TERMINFO\"gone"
        try await reports(try #require(Self.fish), ran: ["config"], variables: variables)
    }

    /// `[shell_integration] enabled = false`: the shell starts as before,
    /// with no marks and no folder.
    @Test(arguments: shells) func withoutTheIntegrationNothingReports(path: String)
        async throws
    {
        let shell = try start(path, integration: false)
        defer { stop(shell) }
        try await wait { shell.terminal.screen().lines.contains { $0.hasPrefix("mine") } }
        shell.pty.write(Data("echo do\"\"ne2\r".utf8))
        try await wait { shell.terminal.screen().lines.contains("done2") }
        #expect(shell.lines("ran").first == (path.hasSuffix("fish") ? "config" : "profile"))
        // fish 4 writes marks of its own; bash none.
        if !path.hasSuffix("fish") {
            #expect(shell.steps().isEmpty)
            #expect(shell.terminal.folder == nil)
        }
    }
}

extension BashFishIntegrationTests {
    /// The shell with TERM=xterm-elabrava and the fake ssh of the zsh tests
    /// first in its path; the log after `commands` and a last line.
    func ssh(_ path: String, _ commands: [String], sshTerminfo: Bool) async throws -> [String] {
        let shell = try start(path, sshTerminfo: sshTerminfo)
        defer { stop(shell) }
        try ZshIntegrationTests.fakeSSH(in: shell.home)
        try await wait { shell.terminal.folder != nil || !shell.steps().isEmpty }
        let fish = path.hasSuffix("fish")
        let first = fish ? "set -gx PATH ~/bin $PATH" : "PATH=~/bin:$PATH"
        let last = "echo \"TERM=$TERM\" >> ~/log"
        shell.pty.write(Data(([first] + commands + [last]).map { $0 + "\r" }.joined().utf8))
        try await wait { shell.lines("log").last == "TERM=xterm-elabrava" }
        return shell.lines("log")
    }

    @Test(arguments: shells) func sshGivesTheHostXterm256color(path: String) async throws {
        let log = try await ssh(path, ["ssh example.test", "ssh -p 2222 example.test uname"], sshTerminfo: false)
        #expect(
            log == [
                "TERM=xterm-256color example.test", "TERM=xterm-256color -p 2222 example.test uname", "TERM=xterm-elabrava",
            ])
    }

    @Test(arguments: shells) func sshInstallsTheEntryOnce(path: String) async throws {
        let commands = [
            "ssh example.test", "ssh example.test", "ssh example.test uname", "ssh -N example.test", "ssh notic.test",
            "ssh notic.test", "ssh -t down.test",
        ]
        let log = try await ssh(path, commands, sshTerminfo: true)
        #expect(
            log == [
                "install example.test", "TERM=xterm-elabrava example.test", "TERM=xterm-elabrava example.test",
                "TERM=xterm-256color example.test uname", "TERM=xterm-256color -N example.test", "install notic.test",
                "TERM=xterm-256color notic.test", "TERM=xterm-256color notic.test", "TERM=xterm-256color -t down.test",
                "TERM=xterm-elabrava",
            ])
    }
}
