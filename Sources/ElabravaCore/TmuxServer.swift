import Foundation

/// `[tmux] launch_agent`: tmux's default server runs under a launch agent of
/// the app (`Contents/Library/LaunchAgents`, registered with `SMAppService`)
/// and not under the tab that started it first.
///
/// macOS judges a program in a tmux pane by the process that started the
/// server (its responsible process). When that is a tab's Elabrava and that
/// Elabrava quits or is upgraded, the server's programs can lose Desktop,
/// Documents and Downloads with no dialog, at the next change of any grant
/// (`docs/history.md`). The agent is the app's own binary (`Elabrava
/// tmux-server`), so macOS judges the programs by the app's identity and
/// grant, and launchd keeps it running while the server runs.
public enum TmuxServer {
    /// The agent's launchd label, which is also its plist's name.
    public static let label = "me.parham1995.elabrava.tmux"
    public static let plistName = label + ".plist"
    /// The app's mode that the agent runs.
    public static let mode = "tmux-server"

    /// The environment of the server, which its panes start from: the
    /// agent's (launchd's), out of any tmux, with what a tab sets for its
    /// programs. The login shell that starts tmux adds the rest.
    public static func environment(_ base: [String: String]) -> [String: String] {
        var environment = TmuxTabs.outside(base)
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Elabrava"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }

    /// The agent's child: the person's login shell, so `PATH` and
    /// `TMUX_TMPDIR` are what a tab has, which runs tmux's server in the
    /// foreground (`-D`). `exec` keeps the server the agent's child.
    public static func arguments(shell: String?, tmux: String) -> [String] {
        let shell = shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        return [shell, "-l", "-c", "exec \(TmuxTabs.quoted(tmux)) -D"]
    }

    /// Shell text that a tab's command starts with: when no server answers,
    /// launchd starts the agent and the tab waits for its server, at most
    /// ten seconds, so the tab's client does not start a server of its own.
    public static func starter(tmux: String, uid: uid_t = getuid(), launchctl: String = "/bin/launchctl") -> String {
        let ready = "\(TmuxTabs.quoted(tmux)) -N list-sessions >/dev/null 2>&1"
        let kick = "\(TmuxTabs.quoted(launchctl)) kickstart gui/\(uid)/\(label) >/dev/null 2>&1"
        return "\(ready) || { \(kick) && _elabrava_n=0 && until \(ready) || [ $_elabrava_n -ge \(waitTenths) ]; do sleep 0.1; "
            + "_elabrava_n=$((_elabrava_n + 1)); done; }; "
    }

    /// How long a tab waits for the agent's server, in tenths of a second.
    static let waitTenths = 100

    /// `starter` for the app's own tmux calls that may start a server (the
    /// scratch pad's `new-session -d`): when no server answers, launchd
    /// starts the agent and this waits for its server, at most ten
    /// seconds. Runs tmux and launchctl, so call it off the main thread.
    public static func start(
        tmux: String, environment: [String: String], uid: uid_t = getuid(), launchctl: String = "/bin/launchctl"
    ) {
        guard !isRunning(tmux: tmux, environment: environment) else { return }
        let kick = Process()
        kick.executableURL = URL(filePath: launchctl)
        kick.arguments = ["kickstart", "gui/\(uid)/\(label)"]
        kick.standardOutput = FileHandle.nullDevice
        kick.standardError = FileHandle.nullDevice
        guard (try? kick.run()) != nil else { return }
        kick.waitUntilExit()
        guard kick.terminationStatus == 0 else { return }
        for _ in 0..<waitTenths {
            if isRunning(tmux: tmux, environment: environment) { return }
            usleep(100_000)
        }
    }

    /// Whether the default server runs without the agent: its parent is
    /// launchd (pid 1), as for a server a client started, which tmux makes
    /// a daemon. Nil when no server answers or it has no session to ask.
    /// `server` is a `-L` name; nil is the default server.
    public static func runsWithoutAgent(
        tmux: String, environment: [String: String], server: String? = nil, parent: (pid_t) -> pid_t? = parentPID
    ) -> Bool? {
        guard
            let pid = TmuxTabs.lines(
                tmux: tmux, ["list-sessions", "-F", "#{pid}"], environment: environment, server: server, timeout: 2)?
                .first.flatMap({ pid_t($0) }),
            let parent = parent(pid)
        else { return nil }
        return parent == 1
    }

    /// The parent of a process, nil when it is gone.
    public static func parentPID(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// Whether a server answers on tmux's default socket.
    public static func isRunning(tmux: String, environment: [String: String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: tmux)
        process.arguments = ["-N", "list-sessions"]
        process.environment = TmuxTabs.outside(environment)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// What the agent did, for its log.
    public enum Outcome: Equatable, Sendable {
        /// tmux is not in `PATH` or Homebrew's folders.
        case noTmux
        /// A server ran already (started by a tab before the agent): the
        /// agent leaves it alone.
        case alreadyRunning
        case spawnFailed(String)
        /// The server ended with this exit code (128 plus a signal).
        case ended(Int32)

        /// The agent's exit code: 0 tells launchd not to start it again
        /// (`KeepAlive` with `SuccessfulExit = false`), so only a server
        /// that failed comes back by itself; a `kill-server` stays.
        public var exitCode: Int32 {
            switch self {
            case .noTmux, .alreadyRunning: 0
            case .spawnFailed: 1
            case .ended(let code): code
            }
        }
    }

    /// The agent's work: start the server as its child and wait for its
    /// end. A signal to the agent is not passed on: the plist's
    /// `AbandonProcessGroup` keeps the server, and its sessions, when
    /// launchd stops the agent.
    public static func run(
        environment base: [String: String], tmux found: String? = nil,
        running: (String, [String: String]) -> Bool = isRunning
    ) -> Outcome {
        guard let tmux = found ?? TmuxTabs.program(environment: base) else { return .noTmux }
        if running(tmux, base) { return .alreadyRunning }
        let environment = environment(base)
        let arguments = arguments(shell: base["SHELL"], tmux: tmux)
        let pid: pid_t
        switch spawn(arguments, environment: environment, directory: base["HOME"]) {
        case .success(let child): pid = child
        case .failure(let message): return .spawnFailed(message.text)
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        let signal = status & 0x7f
        return .ended(signal == 0 ? (status >> 8) & 0xff : 128 + signal)
    }

    struct SpawnFailure: Error { var text: String }

    /// The child in the agent's own process group, with the signals at
    /// their default and none blocked, its input from `/dev/null`.
    private static func spawn(
        _ arguments: [String], environment: [String: String], directory: String?
    ) -> Result<pid_t, SpawnFailure> {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        if let directory { posix_spawn_file_actions_addchdir(&actions, directory) }

        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let failure = posix_spawn(&pid, arguments[0], &actions, &attributes, argv, envp)
        guard failure == 0 else { return .failure(SpawnFailure(text: String(cString: strerror(failure)))) }
        return .success(pid)
    }
}
