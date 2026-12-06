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

    /// `since` (Unix seconds) on the records' clock (`systemUptime`): as
    /// long before `uptime` as it is before `unixNow`. A time to come (the
    /// host's clock is ahead) is now, and no time is now.
    public static func uptime(since: Int?, unixNow: TimeInterval, uptime: TimeInterval) -> TimeInterval {
        guard let since else { return uptime }
        return uptime - max(unixNow - TimeInterval(since), 0)
    }
}
