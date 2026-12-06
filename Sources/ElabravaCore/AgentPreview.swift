import Foundation

/// The preview of the selected line's tmux pane in the agents view
/// (`docs/specs/program-status.md`, What each app does, 7): the last lines
/// that are not blank, captured off the main thread on the default server
/// here, or on a host over its tab's shared connection (`RemoteTmux`). One
/// capture runs at a time and the latest selection wins (`Turn`). ⌘T's
/// list uses the same capture for a running session (`TmuxPicker`).
public enum AgentPreview {
    /// The most lines the preview shows.
    public static let shown = 12
    /// The lines of history a capture reads above the pane's screen.
    public static let history = 40

    /// A pane to capture: the default server's here, or a host's.
    public struct Target: Sendable, Equatable {
        public var pane: String
        public var host: String?

        public init(pane: String, host: String? = nil) {
            self.pane = pane
            self.host = host
        }

        /// The target of an agent's line; nil for a tab's own record, which
        /// has no pane to show.
        public init?(_ agent: Agents.Agent) {
            guard let pane = agent.pane else { return nil }
            self.init(pane: pane, host: agent.host)
        }
    }

    /// tmux's arguments that write `pane`'s screen and the `history` lines
    /// above it, each line that wraps on the screen joined into one (`-J`).
    public static func arguments(pane: String) -> [String] { arguments(target: pane) }

    /// The same for any tmux target of a pane: a pane id (`%3`), or
    /// `=session:` for a session's current window's active pane (⌘T's
    /// preview, `TmuxPicker.previewTarget`).
    public static func arguments(target: String) -> [String] {
        ["capture-pane", "-p", "-J", "-S", "-\(history)", "-t", target]
    }

    /// The captured lines as the preview shows them: cleaned as program
    /// text, with their indentation, without the blank ones, the last
    /// `shown` of them.
    public static func lines(_ captured: [String]) -> [String] {
        let lines = captured.compactMap { raw -> String? in
            let text = ProgramText.cleaned(raw)
            guard !text.isEmpty else { return nil }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
            return String(repeating: " ", count: indent) + text
        }
        return Array(lines.suffix(shown))
    }

    /// The preview of a pane of the default server here; nil when tmux
    /// fails or does not answer within 2 seconds.
    public static func local(
        pane: String, tmux: String, environment: [String: String], server: String? = nil
    ) -> [String]? {
        local(target: pane, tmux: tmux, environment: environment, server: server)
    }

    /// The preview of the pane `target` names on a server here (a pane id,
    /// or `=session:`); nil when tmux fails or does not answer within 2
    /// seconds.
    public static func local(
        target: String, tmux: String, environment: [String: String], server: String? = nil
    ) -> [String]? {
        TmuxTabs.lines(tmux: tmux, arguments(target: target), environment: environment, server: server, timeout: 2)
            .map(lines)
    }

    /// The preview of a pane on `host`, over the connection its tab shares;
    /// nil when ssh or tmux fails or does not answer within 5 seconds.
    public static func remote(
        pane: String, host: String, controlPath: String, ssh: String = "/usr/bin/ssh", environment: [String: String]
    ) -> [String]? {
        TmuxTabs.lines(
            running: ssh, RemoteTmux.arguments(host: host, controlPath: controlPath, tmux: arguments(pane: pane)),
            environment: environment, timeout: 5
        ).map(lines)
    }

    /// Whose capture runs and whose answer is shown, as the person moves
    /// through the list: at most one capture at a time, and only the answer
    /// for the line selected now is shown. A selection while a capture runs
    /// waits; a later one replaces it, so moving fast runs no capture for
    /// the lines passed over.
    public struct Turn<Key: Equatable & Sendable>: Sendable {
        /// The selected line's target; nil for a line with no pane.
        public private(set) var wanted: Key?
        /// The target whose capture runs now.
        public private(set) var running: Key?

        public init() {}

        /// The person selected a line with `key` (nil: no pane). Gives the
        /// target to capture now, or nil when a capture runs or there is
        /// nothing to capture.
        public mutating func select(_ key: Key?) -> Key? {
            wanted = key
            guard let key, running == nil else { return nil }
            running = key
            return key
        }

        /// The running capture answered: `show` says whether its answer is
        /// for the selected line, and `next` is the target to capture now,
        /// when the selection moved while it ran.
        public mutating func finished() -> (show: Bool, next: Key?) {
            let done = running
            running = nil
            if let wanted, wanted != done {
                running = wanted
                return (false, wanted)
            }
            return (done != nil && done == wanted, nil)
        }
    }
}
