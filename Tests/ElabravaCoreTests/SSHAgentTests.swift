import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] ssh_agent` (`SSHAgent`, `docs/specs/tmux-tabs.md` 19): the
/// default server here keeps the app's agent, an ssh tab links a host's
/// forwarded agent for its session, and the prompt hooks take tmux's agent
/// again. Sockets are made by the test; no real host, agent or person's
/// tmux server is used.
@Suite(.serialized) struct SSHAgentTests {
    /// A listening Unix socket at `path`, removed with the object.
    final class Socket {
        let path: String
        private let fd: Int32

        init(_ path: String) throws {
            self.path = path
            try FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            try #require(path.utf8.count < MemoryLayout.size(ofValue: address.sun_path))
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            try #require(bound == 0)
            listen(fd, 1)
        }

        deinit {
            close(fd)
            unlink(path)
        }
    }

    /// A new folder with a short path, so a socket in it fits in 104 bytes.
    final class Home {
        let path: String

        init() throws {
            path =
                FileManager.default.temporaryDirectory.appendingPathComponent(
                    "ea-" + UUID().uuidString.prefix(8)
                ).path
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }

        func file(_ name: String) -> String { (path as NSString).appendingPathComponent(name) }

        func write(_ name: String, _ text: String, executable: Bool = false) throws {
            let file = file(name)
            try FileManager.default.createDirectory(
                atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: file, atomically: true, encoding: .utf8)
            if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file) }
        }

        func lines(_ name: String) -> [String] {
            ((try? String(contentsOfFile: file(name), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }

        deinit { try? FileManager.default.removeItem(atPath: path) }
    }

    // MARK: The settings and the pieces

    @Test func theSettingIsOnByDefault() {
        #expect(Settings.standard.tmuxTabs.sshAgent)
        #expect(Settings.defaults.tmuxTabs.sshAgent)
        #expect(!Settings(config: ConfigFile(text: "[tmux]\nssh_agent = false\n")).tmuxTabs.sshAgent)
        #expect(Settings(config: ConfigFile(text: "[tmux]\nssh_agent = 1\n")).refused == ["tmux.ssh_agent"])
        // Off, a tab's shell gets ELABRAVA_SSH_AGENT=0; on, nothing.
        let folder = ShellIntegrationTests.folder
        #expect(ShellIntegration.environment([:], shell: "/bin/zsh", folder: folder)[SSHAgent.variable] == nil)
        #expect(
            ShellIntegration.environment([:], shell: "/bin/zsh", folder: folder, sshAgent: false)[SSHAgent.variable] == "0")
    }

    @Test func theAppsAgentIsItsSocketOnly() throws {
        let home = try Home()
        let socket = try Socket(home.file("agent"))
        try home.write("file", "")
        #expect(SSHAgent.localSocket(environment: ["SSH_AUTH_SOCK": socket.path]) == socket.path)
        #expect(SSHAgent.localSocket(environment: ["SSH_AUTH_SOCK": home.file("file")]) == nil)
        #expect(SSHAgent.localSocket(environment: ["SSH_AUTH_SOCK": home.file("gone")]) == nil)
        #expect(SSHAgent.localSocket(environment: ["SSH_AUTH_SOCK": ""]) == nil)
        #expect(SSHAgent.localSocket(environment: [:]) == nil)
    }

    @Test func eachSessionHasALinkOfItsOwn() {
        #expect(SSHAgent.linkName(session: "Main") == "agent-Main.sock")
        #expect(SSHAgent.linkName(session: "work-2.x_y") == "agent-work-2.x_y.sock")
        let quoted = SSHAgent.linkName(session: "it's Main")
        #expect(quoted.hasPrefix("agent-it_s_Main-") && quoted.hasSuffix(".sock"))
        // Two names that give the same safe text still have two links.
        #expect(SSHAgent.linkName(session: "a b") != SSHAgent.linkName(session: "a_b"))
        #expect(SSHAgent.linkName(session: "a b") == SSHAgent.linkName(session: "a b"))
        let persian = SSHAgent.linkName(session: "کار")
        #expect(persian.hasPrefix("agent-___-") && persian.count == "agent-___-12345678.sock".count)
        let long = SSHAgent.linkName(session: String(repeating: "x", count: 200))
        #expect(long == "agent-\(String(repeating: "x", count: 24))-\(long.dropFirst(31).prefix(8)).sock")
        #expect(SSHAgent.value(["SSH_AUTH_SOCK=/a/b"]) == "/a/b")
        #expect(SSHAgent.value(["-SSH_AUTH_SOCK"]) == nil)
        #expect(SSHAgent.value([]) == nil)
        #expect(SSHAgent.target(session: "a.b:c;") == "=a_b_c\\;")
    }

    // MARK: A host's tab

    /// The host's tab command, run by `/bin/sh` with a fake ssh, a fake
    /// login shell (`shell`) and a fake tmux that writes down what it gets
    /// and answers `show-environment` with the file `session-env`.
    func connect(
        _ home: Home, session: String = "Main", agent: String?, shell: String = "/bin/sh", sshAgent: Bool = true
    ) throws -> [String] {
        try home.write(
            "bin/ssh", "#!/bin/sh\nfor a; do last=$a; done\nexec /bin/sh -c \"$last\"\n", executable: true)
        try home.write("bin/shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec \(shell) -c \"$2\"\n", executable: true)
        try home.write(
            "bin/tmux",
            """
            #!/bin/sh
            echo "tmux $* | ${SSH_AUTH_SOCK-unset}" >> "$HOME/tmux.log"
            if [ "$1" = show-environment ]; then
                [ -r "$HOME/session-env" ] || { echo 'unknown variable: SSH_AUTH_SOCK' >&2; exit 1; }
                cat "$HOME/session-env"
            fi

            """, executable: true)
        try? FileManager.default.removeItem(atPath: home.file("tmux.log"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", SSHHosts.command(host: "web1", session: session, controlPath: nil, agent: sshAgent),
        ]
        var environment = [
            "PATH": "\(home.file("bin")):/usr/bin:/bin", "HOME": home.path, "SHELL": home.file("bin/shell"),
        ]
        environment["SSH_AUTH_SOCK"] = agent
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return home.lines("tmux.log")
    }

    func link(_ home: Home, _ session: String = "Main") -> String {
        home.file(".ssh/elabrava/" + SSHAgent.linkName(session: session))
    }

    func destination(_ path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
    func aForwardedAgentReachesTheSessionThroughALink(shell: String) throws {
        let home = try Home()
        // OpenSSH 10.1 and later: under ~/.ssh/agent.
        let first = try Socket(home.file(".ssh/agent/s.1"))
        let link = link(home)
        let attach = "tmux new-session -A -s Main ; set-environment -t =Main SSH_AUTH_SOCK \(link) | \(link)"
        #expect(try connect(home, agent: first.path, shell: shell).last == attach)
        #expect(destination(link) == first.path)
        let mode = try FileManager.default.attributesOfItem(atPath: home.file(".ssh/elabrava"))[.posixPermissions] as? Int
        #expect(mode == 0o700)
        // The session has the link now; a connection again points it at
        // the new socket.
        try home.write("session-env", "SSH_AUTH_SOCK=\(link)\n")
        let second = try Socket(home.file(".ssh/agent/s.2"))
        #expect(try connect(home, agent: second.path, shell: shell).last == attach)
        #expect(destination(link) == second.path)
        // A tmux removal, and an old forwarded path, are replaced too.
        try home.write("session-env", "-SSH_AUTH_SOCK\n")
        #expect(try connect(home, agent: first.path, shell: shell).last == attach)
        #expect(destination(link) == first.path)
    }

    @Test func anAgentUnderTmpIsForwardedToo() throws {
        let home = try Home()
        let folder = "/tmp/ssh-elabrava-\(getpid())-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let agent = try Socket(folder + "/agent.1")
        try home.write("session-env", "SSH_AUTH_SOCK=/tmp/ssh-old/agent.9\n")
        let session = "it's a.b"
        let link = link(home, session)
        #expect(
            try connect(home, session: session, agent: agent.path).last
                == "tmux new-session -A -s it's a.b ; set-environment -t =it's a_b SSH_AUTH_SOCK \(link) | \(link)")
        #expect(destination(link) == agent.path)
    }

    @Test func withNoForwardedAgentTheHostIsLeftAlone() throws {
        let home = try Home()
        let plain = "tmux new-session -A -s Main"
        // No agent, a path that is no socket, and a socket that ssh did not
        // forward (an agent of the host's own).
        #expect(try connect(home, agent: nil) == ["\(plain) | unset"])
        #expect(try connect(home, agent: home.file(".ssh/agent/gone")) == ["\(plain) | \(home.file(".ssh/agent/gone"))"])
        let own = try Socket(home.file("own.sock"))
        #expect(try connect(home, agent: own.path) == ["\(plain) | \(own.path)"])
        #expect(!FileManager.default.fileExists(atPath: home.file(".ssh/elabrava")))
        // A session whose agent the person set (ssh-agent-switcher) keeps it.
        let forwarded = try Socket(home.file(".ssh/agent/s.1"))
        try home.write("session-env", "SSH_AUTH_SOCK=\(home.path)/.ssh/switcher.sock\n")
        #expect(try connect(home, agent: forwarded.path).last == "\(plain) | \(forwarded.path)")
        #expect(!FileManager.default.fileExists(atPath: home.file(".ssh/elabrava")))
        // The setting off: the command is the one before it, which asks tmux nothing.
        try FileManager.default.removeItem(atPath: home.file("session-env"))
        #expect(try connect(home, agent: forwarded.path, sshAgent: false) == ["\(plain) | \(forwarded.path)"])
        #expect(
            SSHHosts.command(host: "web1", session: "Main", controlPath: "/s/%C")
                == SSHHosts.command(host: "web1", session: "Main", controlPath: "/s/%C", agent: false))
        #expect(!SSHHosts.command(host: "web1", session: "Main").contains("SSH_AUTH_SOCK"))
    }

    // MARK: This Mac's server

    /// A real private server: a session made with the app's agent, one made
    /// by a client with none, one with the person's own agent and one with
    /// a socket that is gone. After `keepLocal`, a client with no agent
    /// that attaches leaves the first session its agent.
    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func theServerKeepsTheAppsAgent() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let home = try Home()
        let app = try Socket(home.file("app.sock"))
        let mine = try Socket(home.file("mine.sock"))
        let server = "elabrava-test-\(getpid())-agent"
        let base = TmuxTabs.outside(ProcessInfo.processInfo.environment).filter { $0.key != "SSH_AUTH_SOCK" }
        @discardableResult func run(_ agent: String?, _ arguments: String...) -> String { run(agent, arguments) }
        @discardableResult func run(_ agent: String?, _ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            var environment = base
            environment["SSH_AUTH_SOCK"] = agent
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try? process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        func agent(_ scope: String...) -> String { run(nil, ["show-environment"] + scope + ["SSH_AUTH_SOCK"]) }
        // No server: nil, after the wait.
        #expect(SSHAgent.keepLocal(tmux: tmux, environment: base, socket: app.path, server: server, wait: 0.2) == nil)
        run(nil, "new-session", "-d", "-s", "Other", "/bin/sh")
        defer {
            run(nil, "kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        run(app.path, "new-session", "-d", "-s", "Main", "/bin/sh")
        run(nil, "new-session", "-d", "-s", "Mine", "/bin/sh")
        run(nil, "set-environment", "-t", "=Mine", "SSH_AUTH_SOCK", mine.path)
        run(home.file("gone.sock"), "new-session", "-d", "-s", "Stale", "/bin/sh")
        #expect(agent("-t", "=Other") == "-SSH_AUTH_SOCK")
        #expect(agent("-g") == "")

        let pid = try #require(
            SSHAgent.keepLocal(tmux: tmux, environment: base, socket: app.path, server: server, wait: 5))
        #expect(!run(nil, "show-options", "-gv", "update-environment").split(separator: "\n").contains("SSH_AUTH_SOCK"))
        #expect(run(nil, "show-options", "-gv", "update-environment").split(separator: "\n").contains("DISPLAY"))
        #expect(agent("-g") == "SSH_AUTH_SOCK=\(app.path)")
        #expect(agent("-t", "=Main") == "SSH_AUTH_SOCK=\(app.path)")
        #expect(agent("-t", "=Mine") == "SSH_AUTH_SOCK=\(mine.path)")
        // Removed and gone: the session takes the server's.
        #expect(agent("-t", "=Other") == "")
        #expect(agent("-t", "=Stale") == "")
        // The same server again: nothing runs.
        run(nil, "set-environment", "-t", "=Other", "-r", "SSH_AUTH_SOCK")
        #expect(SSHAgent.keepLocal(tmux: tmux, environment: base, socket: app.path, server: server, kept: pid) == pid)
        #expect(agent("-t", "=Other") == "-SSH_AUTH_SOCK")

        // A client with no agent (an ssh login into the Mac), on a pty.
        var master: Int32 = -1
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        let client = forkpty(&master, nil, nil, &size)
        if client == 0 {
            let words: [String] = [tmux, "-L", server, "-f", "/dev/null", "attach", "-t", "=Main"]
            let arguments: [UnsafeMutablePointer<CChar>?] = words.map { word in word.withCString { strdup($0) } } + [nil]
            unsetenv("TMUX")
            unsetenv("SSH_AUTH_SOCK")
            setenv("TERM", "xterm-256color", 1)
            execv(tmux, arguments)
            _exit(127)
        }
        try #require(client > 0)
        defer {
            kill(client, SIGTERM)
            close(master)
            var status: Int32 = 0
            waitpid(client, &status, 0)
        }
        let start = Date()
        while run(nil, "list-clients", "-F", "#{client_pid}") != String(client), Date().timeIntervalSince(start) < 30 {
            usleep(50_000)
        }
        #expect(run(nil, "list-clients", "-F", "#{client_pid}") == String(client))
        #expect(agent("-t", "=Main") == "SSH_AUTH_SOCK=\(app.path)")
    }
}

/// The prompt hooks of `[tmux] ssh_agent`: in a tmux pane whose agent is
/// gone, the shell takes tmux's (the session's, else the server's) at its
/// next prompt, and runs no tmux while its own agent is a socket. A fake
/// tmux answers; `TMUX` names no server.
@MainActor
@Suite(.serialized) struct SSHAgentPromptTests {
    /// zsh, bash 3.2, a newer bash and fish with the app's integration, and
    /// zsh and both bashes with the server script.
    nonisolated static let integrations = ["/bin/zsh"] + BashFishIntegrationTests.shells
    nonisolated static let remotes = ["/bin/zsh"] + BashFishIntegrationTests.bashes

    /// Starts `shell` in `home` with a live agent at `agent`, with the
    /// integration or with the server script (`remote`), types the steps
    /// and gives the lines the shell wrote to `~/agent`.
    func run(_ shell: String, remote: Bool) async throws -> (agent: [String], tmux: [String], live: String) {
        let home = try SSHAgentTests.Home()
        let first = try SSHAgentTests.Socket(home.file("a1.sock"))
        let second = try SSHAgentTests.Socket(home.file("a2.sock"))
        try home.write(
            "bin/tmux",
            """
            #!/bin/sh
            echo "$*" >> "$HOME/tmux.log"
            case $* in
                'show-environment SSH_AUTH_SOCK') echo -SSH_AUTH_SOCK ;;
                'show-environment -g SSH_AUTH_SOCK') echo 'SSH_AUTH_SOCK=\(second.path)' ;;
                *) exit 1 ;;
            esac

            """, executable: true)
        let fish = shell.hasSuffix("fish")
        let zsh = shell.hasSuffix("zsh")
        var environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin", "USER": "test", "BASH_SILENCE_DEPRECATION_WARNING": "1",
            "TMUX": "/nowhere/tmux-0/default,1,0", "TMUX_PANE": "%1", "SSH_AUTH_SOCK": first.path,
        ]
        let arguments: [String]
        let login: Bool
        if remote {
            let startup = (zsh ? "PS1='srv%# '\n" : "PS1='srv\\$ '\n") + ". '\(RemoteShellScriptTests.script.path)'\n"
            try home.write(zsh ? ".zshrc" : ".bashrc", startup)
            environment["ELABRAVA_HOST"] = "web1"
            arguments = zsh ? ["-i"] : ["--noprofile", "--rcfile", home.file(".bashrc"), "-i"]
            login = false
        } else {
            environment = ShellIntegration.environment(environment, shell: shell, folder: ShellIntegrationTests.folder)
            let launch = ShellIntegration.launch(command: nil, environment: environment)
            (arguments, login) = (launch.arguments, launch.login)
        }
        let terminal = Terminal(columns: 200, rows: 10)
        let pty = try Pty(
            command: shell, arguments: arguments, environment: environment, directory: home.path, columns: 200, rows: 10,
            login: login, terminfo: CompiledTerminfo.folder, onOutput: { terminal.write($0) }, onExit: {})
        terminal.onReply = { [weak pty] in pty?.write($0) }
        defer { pty.terminate() }
        try await wait { terminal.shellFolder != nil }
        let steps =
            fish
            ? [
                "set -gx PATH \(home.file("bin")) $PATH", "true", "set -gx SSH_AUTH_SOCK /nowhere/agent.1",
                "echo \"A=$SSH_AUTH_SOCK\" >> ~/agent", "set -gx ELABRAVA_SSH_AGENT 0; set -gx SSH_AUTH_SOCK /nowhere/agent.2",
                "echo \"B=$SSH_AUTH_SOCK\" >> ~/agent", "set -gx ELABRAVA_SSH_AGENT 1; set -e SSH_AUTH_SOCK",
                "echo \"C=$SSH_AUTH_SOCK\" >> ~/agent",
            ]
            : [
                "PATH=\(home.file("bin")):$PATH", "true", "export SSH_AUTH_SOCK=/nowhere/agent.1",
                "echo \"A=$SSH_AUTH_SOCK\" >> ~/agent", "export ELABRAVA_SSH_AGENT=0 SSH_AUTH_SOCK=/nowhere/agent.2",
                "echo \"B=$SSH_AUTH_SOCK\" >> ~/agent", "export ELABRAVA_SSH_AGENT=1; unset SSH_AUTH_SOCK",
                "echo \"C=${SSH_AUTH_SOCK-}\" >> ~/agent",
            ]
        pty.write(Data(steps.map { $0 + "\r" }.joined().utf8))
        try await wait { home.lines("agent").count == 3 }
        return (home.lines("agent"), home.lines("tmux.log"), second.path)
    }

    func wait(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "the wait ended after 30 s", sourceLocation: sourceLocation)
    }

    func check(_ shell: String, remote: Bool) async throws {
        let (agent, tmux, live) = try await run(shell, remote: remote)
        // The session's agent is removed, so the server's is taken; with
        // ELABRAVA_SSH_AGENT=0, and with no agent after a try, no tmux runs.
        #expect(agent == ["A=\(live)", "B=/nowhere/agent.2", "C="])
        #expect(tmux == ["show-environment SSH_AUTH_SOCK", "show-environment -g SSH_AUTH_SOCK"])
    }

    @Test(arguments: integrations) func theIntegrationTakesTmuxsAgentAgain(shell: String) async throws {
        try await check(shell, remote: false)
    }

    @Test(arguments: remotes) func theServerScriptTakesTmuxsAgentAgain(shell: String) async throws {
        try await check(shell, remote: true)
    }
}
