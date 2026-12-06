import Foundation

/// `[quick_terminal] per_project`: the scratch pad (the quick terminal's
/// panel) follows the project of the tab in front, with a tmux session for
/// each project, `<tmux_session>-<project>` (`tmux-tabs.md`, 14). The panel
/// keeps one terminal: its tmux client switches to the project's session.
public enum ScratchPad {
    /// The panel's session for the tab in front. `base` is `[quick_terminal]
    /// tmux_session`; `front` is the session the tab's tmux client shows,
    /// and `folder` the folder its shell reported. A front session that is
    /// a scratch session already is kept; else the session's name, else
    /// the folder's last component, follows `base` and a `-`; with neither,
    /// `base`. Empty when `base` is.
    public static func session(base: String, front: String?, folder: String?) -> String {
        let base = base.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { return "" }
        if let front = front.map(sanitised), !front.isEmpty {
            return front == base || front.hasPrefix(base + "-") ? front : base + "-" + front
        }
        let name = folder.map { sanitised(($0 as NSString).lastPathComponent) } ?? ""
        return name.isEmpty ? base : base + "-" + name
    }

    /// Whether the session `name` is a scratch session of `base`, which gets
    /// no tab of its own.
    public static func isScratch(_ name: String, base: String) -> Bool {
        !base.isEmpty && (name == base || name.hasPrefix(base + "-"))
    }

    /// `name` as a tmux session's name: tmux reads `.` and `:` in a target
    /// as a window and a pane, so each is `_`; spaces at the ends go.
    static func sanitised(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // The root's last component is `/`, which names no project.
        guard name != "/" else { return "" }
        return String(name.map { $0 == "." || $0 == ":" ? "_" : $0 })
    }

    /// The arguments that make `session` in the background, its first
    /// window in `folder` when there is one.
    public static func newArguments(session: String, folder: String?) -> [String] {
        ["new-session", "-d", "-s", TmuxTabs.argument(session)]
            + (folder.map { ["-c", TmuxTabs.argument($0)] } ?? [])
    }

    /// The arguments that move the client `client` (its name, the tty
    /// `list-clients` gives) to `session`, matched exactly.
    public static func switchArguments(client: String, session: String) -> [String] {
        ["switch-client", "-c", client, "-t", "=" + TmuxTabs.argument(session)]
    }

    /// Readies the panel's session for the tab in front and moves the
    /// panel's client there; gives the session, nil when `base` is empty.
    /// `front` is the pid of the tab in front's program (its tmux client,
    /// when it `exec`ed one) and `folder` the folder its shell reported;
    /// `panel` is the pid of the panel's program, nil before the panel is
    /// made. Runs tmux a few times, so call it off the main thread.
    public static func prepare(
        base: String, front: Int32?, folder: String?, panel: Int32?, tmux: String, environment: [String: String],
        server: String? = nil, isFolder: (String) -> Bool = FileManager.default.isFolder(atPath:)
    ) -> String? {
        let clients = TmuxTabs.clients(tmux: tmux, environment: environment, server: server) ?? [:]
        let frontSession = front.flatMap { clients[$0]?.session }
        let session = Self.session(base: base, front: frontSession, folder: folder)
        guard !session.isEmpty else { return nil }
        let client = panel.flatMap { clients[$0] }
        // The same project again: nothing changes.
        if client?.session == session { return session }
        let running = TmuxTabs.sessions(tmux: tmux, environment: environment, server: server) ?? []
        if !running.contains(session) {
            let paneFolder = frontSession.flatMap { name in
                TmuxTabs.lines(
                    tmux: tmux, ["display-message", "-p", "-t", "=" + name + ":", "#{pane_current_path}"],
                    environment: environment, server: server, timeout: 2)?.first
            }
            let start = [paneFolder, folder].compactMap(\.self).first { !$0.isEmpty && isFolder($0) }
            _ = TmuxTabs.lines(
                tmux: tmux, newArguments(session: session, folder: start), environment: environment, server: server,
                timeout: 2)
        }
        if let client {
            _ = TmuxTabs.lines(
                tmux: tmux, switchArguments(client: client.name, session: session), environment: environment, server: server,
                timeout: 2)
        }
        return session
    }
}
