import Foundation

/// `[tmux] tabs`: each tab is a plain tmux client of one session of tmux's
/// default server, so tmux looks and acts as in any terminal (its prefix,
/// status bar, copy mode and popups), and a tab stands for a session.
/// Closing a tab hangs up on its client, which detaches; the session goes on.
public enum TmuxTabs {
    public struct Options: Sendable, Equatable {
        /// A tab for each session at launch, and ⌘T lists the sessions,
        /// tmuxp's layouts and ssh's hosts (`TmuxPicker`).
        public var enabled: Bool
        /// The session to make at launch when the server has none, and the
        /// one an ssh tab attaches to on its host.
        public var session: String
        /// A tmuxp layout, by its file's name without the extension, that
        /// makes the session at launch when no session runs; empty for none.
        public var layout: String
        /// A session that appears while Elabrava runs, and that no client
        /// shows, gets a tab behind the one in front (`TmuxWatch`).
        public var follow: Bool
        /// A notification that names a tmux window when its bell, activity
        /// or silence flag comes on and its session's tab is not in front.
        public var notify: Bool
        /// What an ssh tab does when ssh loses its connection (`Reconnect`).
        public var reconnect: ReconnectMode
        /// This Mac's layout, named after its host (`TmuxLayouts.find`),
        /// makes the session at launch in place of `layout`, and ⌘T lists
        /// it first.
        public var hostLayout: Bool
        /// ⌘T's icons and colours (`TmuxPicker.Rule`).
        public var picker: [TmuxPicker.Rule]
        /// tmux's default server runs under the app's launch agent
        /// (`TmuxServer`), also with the tabs off.
        public var launchAgent: Bool
        /// The ssh agent keeps working in the sessions' panes, here and on
        /// an ssh tab's host (`SSHAgent`).
        public var sshAgent: Bool

        public init(
            enabled: Bool, session: String, layout: String = "", follow: Bool = true, notify: Bool = true,
            reconnect: ReconnectMode = .ask, hostLayout: Bool = true, picker: [TmuxPicker.Rule] = [],
            launchAgent: Bool = true, sshAgent: Bool = true
        ) {
            self.enabled = enabled
            self.session = session
            self.layout = layout
            self.follow = follow
            self.notify = notify
            self.reconnect = reconnect
            self.hostLayout = hostLayout
            self.picker = picker
            self.launchAgent = launchAgent
            self.sshAgent = sshAgent
        }
    }

    /// A program, tmux by default (or tmuxp): the first in `PATH`, then
    /// Homebrew's folders and `/usr/bin`, because an app that the Finder or
    /// the Dock starts gets launchd's short `PATH`. Nil when there is none.
    public static func program(
        _ name: String = "tmux", environment: [String: String],
        executable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let folders = path + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        return folders.lazy.map { ($0 as NSString).appendingPathComponent(name) }.first(where: executable)
    }

    /// The names of the server's sessions, in tmux's order; empty when no
    /// server runs, nil when tmux fails or does not answer within
    /// `timeout`. `server` is a `-L` name; nil is the default server, which
    /// a tab's client also finds, also when `environment` is in a tmux
    /// pane. Runs tmux, which answers in a few milliseconds.
    public static func sessions(
        tmux: String, environment: [String: String], server: String? = nil, timeout: TimeInterval = 2
    ) -> [String]? {
        lines(tmux: tmux, ["list-sessions", "-F", "#{session_name}"], environment: environment, server: server, timeout: timeout)
    }

    /// A client of the server: its name (its tty, as `-c` takes it), the
    /// session it shows and the tty of the pane it shows (`TmuxPaneModes`).
    public struct Client: Sendable, Equatable {
        public var name: String
        public var session: String
        /// Empty when tmux gives none.
        public var paneTTY: String

        public init(name: String, session: String, paneTTY: String = "") {
            self.name = name
            self.session = session
            self.paneTTY = paneTTY
        }
    }

    /// The clients of the server by their pid. A tab's shell `exec`s its
    /// client, so the pid is the tab's. Empty or nil as for `sessions`.
    public static func clients(
        tmux: String, environment: [String: String], server: String? = nil, timeout: TimeInterval = 2
    ) -> [Int32: Client]? {
        lines(
            tmux: tmux, ["list-clients", "-F", "#{client_pid} #{client_name} #{pane_tty} #{session_name}"],
            environment: environment, server: server, timeout: timeout
        ).map(clients)
    }

    /// The lines of `list-clients -F '#{client_pid} #{client_name}
    /// #{pane_tty} #{session_name}'`; a session's name may hold spaces, so
    /// it is last.
    static func clients(_ lines: [String]) -> [Int32: Client] {
        var clients: [Int32: Client] = [:]
        for line in lines {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let pid = Int32(parts[0]), !parts[1].isEmpty, !parts[3].isEmpty else { continue }
            clients[pid] = Client(name: parts[1], session: parts[3], paneTTY: parts[2])
        }
        return clients
    }

    /// The session of a pane (`%3`); nil when tmux does not know it.
    public static func session(
        ofPane pane: String, tmux: String, environment: [String: String], server: String? = nil
    ) -> String? {
        let session = lines(
            tmux: tmux, ["display-message", "-p", "-t", pane, "#{session_name}"], environment: environment, server: server,
            timeout: 2
        )?.first
        return session?.isEmpty == false ? session : nil
    }

    /// The pane (`%3`) whose tty is `tty` (`/dev/ttys012`); nil when no
    /// pane of the server has it.
    public static func pane(ofTTY tty: String, tmux: String, environment: [String: String], server: String? = nil) -> String? {
        let lines = lines(
            tmux: tmux, ["list-panes", "-a", "-F", "#{pane_tty} #{pane_id}"], environment: environment, server: server,
            timeout: 2)
        return lines.flatMap { pane(ofTTY: tty, in: $0) }
    }

    /// The pane of `tty` in the lines of `list-panes -a -F '#{pane_tty} #{pane_id}'`.
    static func pane(ofTTY tty: String, in lines: [String]) -> String? {
        for line in lines {
            let parts = line.split(separator: " ")
            if parts.count == 2, parts[0] == tty, parts[1].first == "%" { return String(parts[1]) }
        }
        return nil
    }

    /// The lines tmux writes for `arguments`; empty when no server runs,
    /// nil when tmux fails otherwise or does not answer within `timeout`,
    /// so that a caller does not take a failure for a server with nothing.
    /// `-u`: an app that the Dock starts has no `LANG`, and without a UTF-8
    /// locale tmux writes a control character or a letter that is not
    /// ASCII (a session named in Persian, an emoji) as `_`.
    static func lines(
        tmux: String, _ arguments: [String], environment: [String: String], server: String?, timeout: TimeInterval
    ) -> [String]? {
        lines(
            running: tmux, ["-u"] + (server.map { ["-L", $0] } ?? []) + arguments, environment: environment,
            timeout: timeout)
    }

    /// The lines `program` writes for `arguments`, as `lines(tmux:…)` reads
    /// them: also ssh that runs tmux on a host (`RemoteTmux`), whose error
    /// is tmux's own.
    static func lines(
        running program: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval
    ) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.environment = outside(environment)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let error = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else { return nil }
        guard process.terminationStatus == 0 else {
            return noServer(String(decoding: error, as: UTF8.self)) ? [] : nil
        }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// Whether tmux's error says that no server runs: its socket is not
    /// there, or no server listens on it. tmux 3.8 writes `error connecting
    /// to <path> (No such file or directory)` for the first and `no server
    /// running on <path>` for the second.
    static func noServer(_ error: String) -> Bool {
        error.hasPrefix("no server running on ")
            || (error.hasPrefix("error connecting to ") && error.contains("(No such file or directory)"))
    }

    /// Runs `query`, which asks tmux, off the main thread and gives its
    /// answer to `then` on the main actor. tmux answers in a few
    /// milliseconds, but a server that hangs must not stop the keys.
    public static func ask<Answer: Sendable>(
        _ query: @escaping @Sendable () -> Answer, then: @escaping @Sendable @MainActor (Answer) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let answer = query()
            await then(answer)
        }
    }

    /// `environment` with no tmux pane in it. An app started from a tmux
    /// pane (`open -n` there) has the pane's `TMUX`, and with it a tab's
    /// tmux would go to that server, not the default one, and refuse to
    /// attach inside itself; a tab is never in the pane that started the app.
    public static func outside(_ environment: [String: String]) -> [String: String] {
        environment.filter { $0.key != "TMUX" && $0.key != "TMUX_PANE" }
    }

    /// A tab that the app opened for a session, as `tab(showing:in:clients:)`
    /// reads it: its id, its shell's pid (nil before the shell starts) and
    /// the session it was opened for.
    public struct OpenedTab: Sendable, Equatable {
        public var id: Int
        public var pid: Int32?
        public var session: String?

        public init(id: Int, pid: Int32?, session: String?) {
            self.id = id
            self.pid = pid
            self.session = session
        }
    }

    /// The tab that shows `session`: the first whose client shows it, else
    /// the first that was opened for it and has no client yet, because its
    /// shell has not attached. Without the second, a tab that `ctl session`
    /// opened and one that the app opens when it follows tmux both open for
    /// a session that a script made (`tmux-tabs.md`, 12).
    public static func tab(showing session: String, in tabs: [OpenedTab], clients: [Int32: Client]) -> Int? {
        if let shown = tabs.first(where: { tab in tab.pid.flatMap { clients[$0]?.session } == session }) {
            return shown.id
        }
        return tabs.first { tab in tab.session == session && tab.pid.flatMap { clients[$0] } == nil }?.id
    }

    /// The sessions that get a tab of their own, at launch and when the app
    /// follows tmux (`tmux-tabs.md`, 14): all but the quick terminal's
    /// (`quick`), which its panel shows. A quick terminal that names
    /// `[tmux] session` (`main`) shares it, and it keeps its tab. With
    /// `perProject`, each `<quick>-…` session is the panel's too
    /// (`ScratchPad`), but `main` keeps its tab.
    public static func tabSessions(_ sessions: [String], quick: String, main: String, perProject: Bool = false) -> [String] {
        guard !quick.isEmpty else { return sessions }
        return sessions.filter { session in
            guard session != main else { return true }
            return perProject ? !ScratchPad.isScratch(session, base: quick) : session != quick
        }
    }

    /// The command a tab's shell runs: attach to `session`, or make it when
    /// it is not there (`new-session -A`). An empty name makes a session
    /// that tmux names. `exec`, so the tab ends when tmux ends: a detach
    /// (prefix d) or the session's end closes the tab. `starter`
    /// (`TmuxServer.starter`) goes first when the launch agent runs the
    /// server.
    public static func command(tmux: String, session: String, starter: String = "") -> String {
        let name = session.trimmingCharacters(in: .whitespaces)
        return starter + "exec \(quoted(tmux)) new-session" + (name.isEmpty ? "" : " -A -s \(quoted(name))")
    }

    /// An argument of a tmux command as tmux's parser keeps it: an argument
    /// that ends in `;` ends the command, unless the `;` is written `\;`.
    static func argument(_ text: String) -> String {
        text.hasSuffix(";") ? String(text.dropLast()) + "\\;" : text
    }

    /// `text` in single quotes for the shell, so no character in it acts.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
