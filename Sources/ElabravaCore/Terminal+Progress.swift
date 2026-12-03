import Foundation
import GhosttyVt

/// A program's progress reports (OSC 9;4), which libghostty-vt parses.
extension Terminal {
    /// The library's callback for progress reports, from `connect`. A full
    /// reset (RIS) calls it with a remove first.
    func connectProgress() {
        let progress: GhosttyTerminalProgressReportFn = { _, userdata, report in
            guard let userdata, let report else { return }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            let state: ProgressReport.State? =
                switch report.pointee.state {
                case GHOSTTY_TERMINAL_PROGRESS_STATE_REMOVE: .remove
                case GHOSTTY_TERMINAL_PROGRESS_STATE_SET: .set
                case GHOSTTY_TERMINAL_PROGRESS_STATE_ERROR: .error
                case GHOSTTY_TERMINAL_PROGRESS_STATE_INDETERMINATE: .indeterminate
                case GHOSTTY_TERMINAL_PROGRESS_STATE_PAUSE: .pause
                default: nil
                }
            let percent = Int(report.pointee.progress)
            if let state { terminal.onProgress?(ProgressReport(state, percent: percent < 0 ? nil : percent)) }
        }
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT, unsafeBitCast(progress, to: UnsafeRawPointer.self))
    }
}
