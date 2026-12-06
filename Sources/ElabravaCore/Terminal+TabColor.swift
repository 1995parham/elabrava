import Foundation
import GhosttyVt

/// iTerm2's tab colour (OSC 6) and Elabrava's pane of a program status
/// report (OSC 7502), which libghostty-vt does not implement: it hands the
/// sequence to the unknown sequence callback, and `TabColors.ProgramReport`
/// or `PaneReport` reads it.
extension Terminal {
    /// The most bytes of a sequence the library does not implement that it
    /// keeps for the callback: an OSC 6 or 7502 report is short, and any
    /// limit up to 2048 bytes uses a buffer the library has already.
    static let unknownSequenceBytes = 64

    /// The library's callback for sequences it does not implement, from
    /// `connect`.
    func connectTabColor() {
        let unknown: GhosttyTerminalUnknownSequenceFn = { _, userdata, sequence in
            guard let userdata, let sequence, sequence.pointee.tag == GHOSTTY_TERMINAL_UNKNOWN_SEQUENCE_OSC else { return }
            let osc = sequence.pointee.value.osc
            guard !osc.truncated else { return }
            let content = String(osc.content)
            let terminal = Terminal.from(userdata)
            if let pane = PaneReport.pane(ofSequence: content) {
                terminal.onPaneReport?(pane)
                return
            }
            guard let report = TabColors.ProgramReport(content) else { return }
            let color = report.applied(to: terminal.tabColor)
            guard color != terminal.tabColor else { return }
            terminal.tabColor = color
            terminal.onTabColor?(color)
        }
        var bytes = Self.unknownSequenceBytes
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_UNKNOWN_SEQUENCE, unsafeBitCast(unknown, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_UNKNOWN_MAX_BYTES, &bytes)
    }
}
