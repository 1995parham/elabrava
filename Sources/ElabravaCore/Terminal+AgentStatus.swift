import Foundation
import GhosttyVt

/// A program's status reports (OSC 7501), which libghostty-vt parses and
/// checks. The library keeps no records (`AgentStatusWatch` does) and
/// answers the support query (`OSC 7501 ; ?`) itself through `onReply`,
/// while the callback is set.
extension Terminal {
    /// Sets the callback when `[agent_status] enabled`, else removes it: the
    /// reports are then dropped and the query gets no answer.
    public func apply(_ options: AgentStatusOptions) {
        guard options.enabled else {
            ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS, nil)
            return
        }
        let status: GhosttyTerminalProgramStatusFn = { _, userdata, report in
            guard let userdata, let report else { return }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            let state: AgentReport.State? =
                switch report.pointee.state {
                case GHOSTTY_PROGRAM_STATUS_STATE_IDLE: .idle
                case GHOSTTY_PROGRAM_STATUS_STATE_WORKING: .working
                case GHOSTTY_PROGRAM_STATUS_STATE_DONE: .done
                case GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED: .blocked
                case GHOSTTY_PROGRAM_STATUS_STATE_ERROR: .error
                case GHOSTTY_PROGRAM_STATUS_STATE_CLEAR: .clear
                default: nil
                }
            let kind: AgentReport.Kind? =
                switch report.pointee.kind {
                case GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION: .permission
                case GHOSTTY_PROGRAM_STATUS_KIND_QUESTION: .question
                case GHOSTTY_PROGRAM_STATUS_KIND_AUTH: .auth
                default: nil
                }
            guard let state else { return }
            let percent = Int(report.pointee.progress)
            terminal.onAgentStatus?(
                AgentReport(
                    state, kind: kind, percent: percent < 0 ? nil : percent, id: String(report.pointee.id),
                    app: String(report.pointee.app), title: String(report.pointee.title),
                    message: String(report.pointee.message)))
        }
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS, unsafeBitCast(status, to: UnsafeRawPointer.self))
    }
}
