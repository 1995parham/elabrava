import Foundation

/// tmux on an ssh host, reached through the connection the host's tab
/// shares (`docs/specs/remote-program-status.md`): the agents view names a
/// remote pane's window, drops the records of a pane that closed, and shows
/// a pane, as it does with the default server here. A host's tab opens ssh
/// as the master of a shared connection (`masterOptions`); each command
/// here runs over it, with no new login and no keys typed into the client.
public enum RemoteTmux {
    /// The folder of the shared connections' sockets: `ssh` in the state
    /// folder (0700). Nil with no state folder (a test copy).
    public static func controlFolder(environment: [String: String]) -> URL? {
        Session.stateFolder(environment: environment)?.appending(path: "ssh", directoryHint: .isDirectory)
    }

    /// ssh's `ControlPath` in `folder`: `%C`, a hash of the host, the port
    /// and the user, keeps the path short (a Unix socket's is at most 104
    /// bytes) and gives each destination its own socket.
    public static func controlPath(folder: URL) -> String {
        folder.appending(path: "%C", directoryHint: .notDirectory).path(percentEncoded: false)
    }

    /// The `ControlPath` for a new host's tab, its folder made first (0700,
    /// as the state folder's other parts); nil with no state folder or when
    /// the folder cannot be made, and the tab then shares nothing.
    public static func preparedControlPath(environment: [String: String]) -> String? {
        guard let folder = controlFolder(environment: environment) else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        return controlPath(folder: folder)
    }

    /// The options of a host's tab: the first tab of a destination becomes
    /// the master, another tab to it shares the connection, and the master
    /// lives as long as its tab (`ControlPersist=no`).
    public static func masterOptions(controlPath: String) -> [String] {
        ["-o", "ControlMaster=auto", "-o", "ControlPath=\(controlPath)", "-o", "ControlPersist=no"]
    }

    /// ssh's arguments that run `tmux -u <arguments>` on `host` over the
    /// shared connection, as the host's login shell would find tmux. It
    /// never becomes a master, never asks for a password (`BatchMode`) and
    /// has no terminal. A bare `;` stays a separator of tmux's commands.
    public static func arguments(host: String, controlPath: String, tmux arguments: [String]) -> [String] {
        let command = (["tmux", "-u"] + arguments).map(TmuxTabs.quoted).joined(separator: " ")
        let remote = "exec \"${SHELL:-/bin/sh}\" -lc \(TmuxTabs.quoted(command))"
        return [
            "-o", "ControlMaster=no", "-o", "ControlPath=\(controlPath)", "-o", "BatchMode=yes", "-T", "--", host, remote,
        ]
    }

    /// Every pane of the host's default server with its window and its
    /// agent's options, as `TmuxPaneSearch.panes` gives them here; nil when
    /// ssh or tmux fails or does not answer.
    public static func panes(
        host: String, controlPath: String, ssh: String = "/usr/bin/ssh", environment: [String: String]
    ) -> [TmuxPaneSearch.Pane]? {
        TmuxTabs.lines(
            running: ssh,
            arguments(host: host, controlPath: controlPath, tmux: ["list-panes", "-a", "-F", TmuxPaneSearch.paneFormat]),
            environment: environment, timeout: 5
        ).map(TmuxPaneSearch.panes)
    }
}
