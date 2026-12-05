import Foundation

/// The windows of every session of the tmux server in the command palette
/// (⇧⌘P), so that one search reaches any window: each line shows the
/// session's tab ([tmux] tabs) and then makes the window that session's
/// current one.
public enum TmuxWindows {
    /// One window of a session.
    public struct Window: Sendable, Equatable {
        public var session: String
        public var index: Int
        public var name: String
        /// The folder of its active pane.
        public var folder: String

        public init(session: String, index: Int, name: String, folder: String) {
            self.session = session
            self.index = index
            self.name = name
            self.folder = folder
        }

        /// The target `select-window -t` takes; `=` matches the name
        /// exactly.
        public var target: String { "=\(session):\(index)" }
        /// As the palette names it: "Main: 2 nvim".
        public var title: String { "\(session): \(index) \(name)" }
    }

    /// Every session's windows, in tmux's order. Empty when tmux does not
    /// answer, as for `TmuxTabs.sessions`.
    public static func read(tmux: String, environment: [String: String], server: String? = nil) -> [Window] {
        let format = ["#{session_name}", "#{window_index}", "#{window_name}", "#{pane_current_path}"]
            .joined(separator: TmuxBindings.separator)
        return parse(
            TmuxTabs.lines(
                tmux: tmux, ["list-windows", "-a", "-F", format], environment: environment, server: server, timeout: 2))
    }

    /// The lines of `list-windows -a -F` with the session, the index, the
    /// name and the folder.
    static func parse(_ lines: [String]) -> [Window] {
        lines.compactMap { line in
            let fields = line.components(separatedBy: TmuxBindings.separator)
            guard fields.count == 4, !fields[0].isEmpty, let index = Int(fields[1]) else { return nil }
            return Window(session: fields[0], index: index, name: fields[2], folder: fields[3])
        }
    }

    /// The palette's line for each window: "Main: 2 nvim", with its folder.
    public static func items(_ windows: [Window], home: String) -> [PaletteItem] {
        windows.map { window in
            PaletteItem(
                id: "tmux-window:\(window.index):\(window.session)", title: window.title,
                detail: window.folder.isEmpty ? "tmux window" : Palette.abbreviate(window.folder, home: home),
                keywords: ["Go to Window", "tmux window"])
        }
    }

    /// The session and the index of a line's id; nil for another line.
    public static func window(_ id: String) -> (session: String, index: Int)? {
        guard id.hasPrefix("tmux-window:") else { return nil }
        let rest = id.dropFirst("tmux-window:".count)
        guard let colon = rest.firstIndex(of: ":"), let index = Int(rest[..<colon]) else { return nil }
        let session = String(rest[rest.index(after: colon)...])
        return session.isEmpty ? nil : (session, index)
    }
}
