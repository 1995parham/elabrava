import Foundation

/// The main record of an agent that its hook keeps on its own tmux pane as
/// pane user options (`set-option -p @agent_state …`), so a terminal that
/// starts again, or a second one attached to the same server, finds every
/// running agent at once (`docs/specs/program-status.md`, records 9). The
/// options are read with the panes' windows (`TmuxPaneSearch.panes`).
public enum TmuxAgentOptions {
    /// The options in the order `list-panes -F` gives them, after the
    /// pane's window.
    static let names = ["@agent_state", "@agent_kind", "@agent_app", "@agent_title", "@agent_msg", "@agent_since"]

    /// A pane's record as its options give it.
    public struct Record: Sendable, Equatable {
        /// The record, with no id: the agent's main record of its pane.
        public var report: AgentReport
        /// When it took its state, in whole Unix seconds; nil when the
        /// option is not a whole number.
        public var since: Int?

        public init(report: AgentReport, since: Int?) {
            self.report = report
            self.since = since
        }
    }

    /// The record of the options' values in the order of `names`; nil when
    /// `@agent_state` is unset or not a state (`clear` is none). A kind
    /// other than blocked's, and one tmux does not know, is none; the text
    /// is cleaned as a report's.
    static func record(_ values: [String]) -> Record? {
        guard values.count == names.count, let state = AgentReport.State(rawValue: values[0]), state != .clear
        else { return nil }
        let report = AgentReport(
            state, kind: AgentReport.Kind(rawValue: values[1]), app: values[2], title: values[3], message: values[4])
        return Record(report: report, since: Int(values[5]))
    }

    /// The shells a pane's current command (`#{pane_current_command}`) is
    /// when no program runs in it.
    static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "nu"]

    /// Whether `command` is a shell, a login shell's `-` in front of its
    /// name taken away.
    public static func isShell(_ command: String) -> Bool {
        shells.contains(command.hasPrefix("-") ? String(command.dropFirst()) : command)
    }

    /// Whether `record` outlived its agent: it says working or blocked
    /// while its pane runs only a shell, so nothing will clear it. Done,
    /// error and idle stay: a finished agent's result waits to be seen.
    public static func isLeftBehind(_ record: Record?, command: String) -> Bool {
        guard let state = record?.report.state else { return false }
        return (state == .working || state == .blocked) && isShell(command)
    }

    /// tmux's arguments that unset the six options of `pane`, in one call;
    /// with `whileRunning`, only while the pane's current command is still
    /// that one (`if-shell -F`), so an agent that started in the pane since
    /// tmux was asked keeps its options. Nil for a pane that is not tmux's
    /// `%` and digits, or a command that is not a shell (it goes into a
    /// format).
    public static func unsetting(pane: String, whileRunning command: String? = nil) -> [String]? {
        guard pane.count >= 2, pane.first == "%", pane.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        let unsets = names.map { ["set-option", "-p", "-u", "-t", pane, $0] }
        guard let command else { return Array(unsets.joined(separator: [";"])) }
        guard isShell(command) else { return nil }
        return [
            "if-shell", "-F", "-t", pane, "#{==:#{pane_current_command},\(command)}",
            unsets.map { $0.joined(separator: " ") }.joined(separator: " ; "),
        ]
    }

    /// Unsets the options of a pane of the default server here (`server`,
    /// a `-L` name, for a test); false when tmux fails or does not answer
    /// within 2 seconds.
    public static func unsetLocal(
        pane: String, whileRunning command: String? = nil, tmux: String, environment: [String: String],
        server: String? = nil
    ) -> Bool {
        guard let arguments = unsetting(pane: pane, whileRunning: command) else { return false }
        return AgentReply.succeeds(
            running: tmux, ["-u"] + (server.map { ["-L", $0] } ?? []) + arguments, environment: environment, timeout: 2)
    }

    /// Unsets the options of a pane on `host`, over the connection its tab
    /// shares; false when ssh or tmux fails or does not answer within 5
    /// seconds.
    public static func unsetRemote(
        pane: String, whileRunning command: String? = nil, host: String, controlPath: String,
        ssh: String = "/usr/bin/ssh", environment: [String: String]
    ) -> Bool {
        guard let arguments = unsetting(pane: pane, whileRunning: command) else { return false }
        return AgentReply.succeeds(
            running: ssh, RemoteTmux.arguments(host: host, controlPath: controlPath, tmux: arguments),
            environment: environment, timeout: 5)
    }

    /// `since` (Unix seconds) on the records' clock (`systemUptime`): as
    /// long before `uptime` as it is before `unixNow`. A time to come (the
    /// host's clock is ahead) is now, and no time is now.
    public static func uptime(since: Int?, unixNow: TimeInterval, uptime: TimeInterval) -> TimeInterval {
        guard let since else { return uptime }
        return uptime - max(unixNow - TimeInterval(since), 0)
    }
}
