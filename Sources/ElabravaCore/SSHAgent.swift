import Foundation

/// `[tmux] ssh_agent` (`tmux-tabs.md`, 19): the ssh agent keeps working in
/// the panes of tmux sessions, here and on the hosts of ssh tabs.
///
/// tmux copies `SSH_AUTH_SOCK` from each client that attaches into its
/// session (`update-environment`), and a client with no agent removes it.
/// Here the app takes `SSH_AUTH_SOCK` out of that list on its own server
/// and gives the server its agent (`keepLocal`). On a host the agent that
/// ssh forwards has a new socket for each connection: an ssh tab links a
/// fixed path to it before it attaches, and gives the session that path
/// (`remote`), so a pane's shell keeps an agent across reconnections.
/// Shells that started before see a socket that is gone; the shell
/// integration's prompt hook reads the session's path again.
public enum SSHAgent {
    /// `ELABRAVA_SSH_AGENT=0` in a tab's environment turns the prompt hook
    /// off: the app sets it when `[tmux] ssh_agent` is false.
    public static let variable = "ELABRAVA_SSH_AGENT"

    /// Whether `path` is a Unix socket (a link to one counts).
    public static func isSocket(_ path: String) -> Bool {
        var status = stat()
        return !path.isEmpty && stat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFSOCK
    }

    /// The app's own agent: its `SSH_AUTH_SOCK` when that is a socket; nil
    /// when it is unset or not a socket, and then the app does nothing.
    public static func localSocket(
        environment: [String: String], isSocket: (String) -> Bool = isSocket
    ) -> String? {
        guard let path = environment["SSH_AUTH_SOCK"], isSocket(path) else { return nil }
        return path
    }

    /// `update-environment` without `SSH_AUTH_SOCK`, wherever it is in the
    /// list: tmux 3.6 changed the default order, so no index is safe.
    static let listWithoutAgent = "#{s/(^| )SSH_AUTH_SOCK( |$)/ /:update-environment}"

    /// The server's pid, as `keepLocal` gives it and takes it back.
    public typealias Server = Int32

    /// The default server (`server`, a `-L` name, for a test) keeps the
    /// app's agent: `SSH_AUTH_SOCK` leaves `update-environment`, the
    /// server's own value becomes `socket` unless it is a socket already,
    /// and a session whose value is removed or is not a socket loses its
    /// value, so its new panes take the server's. A session whose value is
    /// a socket is the person's choice and stays. Waits up to `wait` for a
    /// server, since a new tab may start it. Gives the server's pid, or
    /// nil when no server answered; when that pid is `kept`, nothing runs
    /// again. Runs tmux, so call it off the main thread.
    public static func keepLocal(
        tmux: String, environment: [String: String], socket: String, server: String? = nil, kept: Server? = nil,
        wait: TimeInterval = 10, isSocket: (String) -> Bool = isSocket
    ) -> Server? {
        func ask(_ arguments: [String]) -> [String]? {
            TmuxTabs.lines(tmux: tmux, arguments, environment: environment, server: server, timeout: 2)
        }
        let start = Date()
        var pid: Server?
        while pid == nil {
            pid = ask(["display-message", "-p", "#{pid}"])?.first.flatMap { Server($0) }
            if pid == nil {
                guard Date().timeIntervalSince(start) < wait else { return nil }
                usleep(100_000)
            }
        }
        guard let pid, pid != kept else { return pid }
        _ = ask(["set-option", "-gF", "update-environment", listWithoutAgent])
        if value(ask(["show-environment", "-g", "SSH_AUTH_SOCK"])).map(isSocket) != true {
            _ = ask(["set-environment", "-g", "SSH_AUTH_SOCK", socket])
        }
        for session in ask(["list-sessions", "-F", "#{session_name}"]) ?? [] {
            let target = "=" + TmuxTabs.argument(session)
            guard let lines = ask(["show-environment", "-t", target, "SSH_AUTH_SOCK"]), !lines.isEmpty,
                value(lines).map(isSocket) != true
            else { continue }
            _ = ask(["set-environment", "-t", target, "-u", "SSH_AUTH_SOCK"])
        }
        return pid
    }

    /// The path of `show-environment`'s line `SSH_AUTH_SOCK=path`; nil for
    /// a removed value (`-SSH_AUTH_SOCK`) and for none.
    static func value(_ lines: [String]?) -> String? {
        guard let line = lines?.first, line.hasPrefix("SSH_AUTH_SOCK=") else { return nil }
        return String(line.dropFirst("SSH_AUTH_SOCK=".count))
    }

    /// The folder of the links on a host, under its home folder: never in
    /// `~/.ssh/agent`, which OpenSSH 10.1 and later keeps for its own
    /// sockets and cleans (`ssh-agent -u`).
    static let linkFolder = ".ssh/elabrava"

    /// The file name of a session's link: `agent-<name>.sock`, the name with
    /// each character but `[A-Za-z0-9._-]` as `_`. A name that changes so,
    /// or is longer than 32 bytes, keeps 24 of them and adds a hash of the
    /// whole name, so two sessions never share a link and the path stays
    /// far below a socket path's 104 bytes.
    public static func linkName(session: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let safe = String(session.map { allowed.contains($0) ? $0 : "_" })
        guard safe != session || safe.utf8.count > 32 || safe.isEmpty else { return "agent-\(safe).sock" }
        // FNV-1a, 32 bits: the same name gives the same file on each connection.
        var hash: UInt32 = 0x811c_9dc5
        for byte in session.utf8 { hash = (hash ^ UInt32(byte)) &* 0x0100_0193 }
        return "agent-\(safe.prefix(24))-\(String(format: "%08x", hash)).sock"
    }

    /// tmux's name for a session that `new-session -s name` makes: tmux
    /// writes `.` and `:` as `_`. `=` before it in a target matches it
    /// exactly.
    static func target(session: String) -> String {
        "=" + TmuxTabs.argument(String(session.map { $0 == "." || $0 == ":" ? "_" : $0 }))
    }

    /// The forwarded sockets, as `case` patterns of sh: sshd's under
    /// `/tmp/ssh-` (`/private/tmp` on a Mac) before OpenSSH 10.1, and under
    /// `~/.ssh/agent/` from 10.1 on.
    static let forwarded = #"/tmp/ssh-*|/private/tmp/ssh-*|"$HOME"/.ssh/agent/*"#

    /// The host's shell text, in POSIX sh, that goes before `exec tmux
    /// new-session -A -s <session>` in an ssh tab, and what goes after
    /// that command (`"$@"`). When `SSH_AUTH_SOCK` is a forwarded socket
    /// and the session has no value of the person's own, it links
    /// `~/.ssh/elabrava/agent-<session>.sock` to the socket, gives tmux the
    /// link, and has tmux set it on the session after the attach. With no
    /// forwarded agent, or a session whose value is another (such as
    /// ssh-agent-switcher's), it does nothing and tmux attaches as before.
    static func remote(session: String) -> (before: String, after: String) {
        let link = "\"$HOME\"/\(linkFolder)/\(linkName(session: session))"
        let target = TmuxTabs.quoted(target(session: session))
        let before =
            "set --; _elabrava_link=\(link); "
            + "if [ -S \"${SSH_AUTH_SOCK-}\" ]; then case $SSH_AUTH_SOCK in \(forwarded)) "
            + "_elabrava_value=$(tmux show-environment -t \(target) SSH_AUTH_SOCK 2>/dev/null); "
            + "case ${_elabrava_value#SSH_AUTH_SOCK=} in \(forwarded)|\"$_elabrava_link\"|-SSH_AUTH_SOCK|'') "
            + "(umask 077 && mkdir -p \"$HOME\"/\(linkFolder)) && ln -sfn \"$SSH_AUTH_SOCK\" \"$_elabrava_link\" "
            + "&& SSH_AUTH_SOCK=$_elabrava_link && export SSH_AUTH_SOCK "
            + "&& set -- \\; set-environment -t \(target) SSH_AUTH_SOCK \"$_elabrava_link\" ;; "
            + "esac ;; esac; fi; "
        return (before, " \"$@\"")
    }
}
