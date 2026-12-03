import Foundation
import GhosttyVt

/// Light and dark reports: the library answers a program's `CSI ? 996 n`
/// with `CSI ? 997 ; 1 n` (dark) or `CSI ? 997 ; 2 n` (light) from the
/// scheme it asks this terminal for. It sends nothing by itself when the
/// scheme changes; `apply(_:)` does, to a program that set mode 2031.
extension Terminal {
    /// The scheme a program hears of: the one of the theme that shows.
    public var colorScheme: ColorScheme { scheme }

    /// Shows `new` to the programs: when it differs and a program set mode
    /// 2031, the report goes to its input, as the answer to a query would.
    public func apply(_ new: ColorScheme) {
        guard new != scheme else { return }
        scheme = new
        guard mode(2031), let report = Terminal.report(new) else { return }
        if heldAnswer != nil {
            // A clipboard read waits for the person: keep the order of the answers.
            heldAnswer?.append(report)
        } else {
            onReply?(report)
        }
    }

    /// The library asks for the scheme when a program sends `CSI ? 996 n`.
    func connectColorScheme() {
        let query: GhosttyTerminalColorSchemeFn = { _, userdata, out in
            guard let userdata, let out else { return false }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            out.pointee = terminal.scheme == .dark ? GHOSTTY_COLOR_SCHEME_DARK : GHOSTTY_COLOR_SCHEME_LIGHT
            return true
        }
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_SCHEME, unsafeBitCast(query, to: UnsafeRawPointer.self))
    }

    /// The bytes of a report, the same as the library's answer to a query.
    static func report(_ scheme: ColorScheme) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 16)
        var written = 0
        let value = scheme == .dark ? GHOSTTY_COLOR_SCHEME_DARK : GHOSTTY_COLOR_SCHEME_LIGHT
        guard ghostty_color_scheme_report_encode(value, &buffer, buffer.count, &written) == GHOSTTY_SUCCESS else {
            return nil
        }
        return Data(buffer.prefix(written))
    }
}
