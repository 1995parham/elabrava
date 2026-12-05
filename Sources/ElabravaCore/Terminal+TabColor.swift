import Foundation
import GhosttyVt

/// iTerm2's tab colour (OSC 6), which libghostty-vt does not implement: it
/// hands the sequence to the unknown sequence callback, and
/// `TabColors.ProgramReport` reads it.
extension Terminal {
    /// The most bytes of a sequence the library does not implement that it
    /// keeps for the callback: an OSC 6 report is short, and any limit up
    /// to 2048 bytes uses a buffer the library has already.
    static let unknownSequenceBytes = 64

    /// The library's callback for sequences it does not implement, from
    /// `connect`.
    func connectTabColor() {
        let unknown: GhosttyTerminalUnknownSequenceFn = { _, userdata, sequence in
            guard let userdata, let sequence, sequence.pointee.tag == GHOSTTY_TERMINAL_UNKNOWN_SEQUENCE_OSC else { return }
            let osc = sequence.pointee.value.osc
            guard !osc.truncated, let report = TabColors.ProgramReport(String(osc.content)) else { return }
            let terminal = Terminal.from(userdata)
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
