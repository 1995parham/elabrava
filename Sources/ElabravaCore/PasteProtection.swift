import Foundation

/// Whether a paste may go at once or the person is asked first
/// (`[clipboard] paste_protection`), so one wrong paste cannot run
/// commands, also on a server over ssh. The rule is the one of
/// libghostty-vt's `isSafeWith` (paste.zig), and it adds the control
/// characters that `ghostty_paste_encode` keeps, since they edit a command
/// line that is not in a bracketed paste.
public enum PasteProtection {
    /// Why a paste asks.
    public enum Reason: String, Sendable, CaseIterable {
        /// A line end (`\n` or `\r`) without bracketed paste: each line runs
        /// as it arrives, like a Return typed after it.
        case lineEnd
        /// A control character that the encoder keeps (⌃A, ⌃K, ⌃X, ⌃Y and
        /// others) without bracketed paste: it moves, cuts or yanks in the
        /// command line, or starts a key sequence there.
        case controlCharacter
        /// The end of a bracketed paste, `ESC [ 201 ~`, with or without
        /// bracketed paste. The encoder makes its ESC a space, so it cannot
        /// end the frame, but text that holds it was made to.
        case endOfPaste
    }

    /// What to do with a paste.
    public enum Decision: Sendable, Equatable {
        case safe
        /// Ask first, for these reasons in the order of `Reason.allCases`.
        case ask([Reason])
    }

    /// The end of a bracketed paste.
    public static let endOfPaste = "\u{1b}[201~"

    /// The control characters that `ghostty_paste_encode` makes spaces in
    /// every paste (xterm's list): they are safe to paste.
    static let stripped: Set<UInt8> = [
        0x00, 0x03, 0x04, 0x05, 0x08, 0x0F, 0x11, 0x12, 0x13, 0x15, 0x16, 0x17, 0x1A, 0x1B, 0x1C, 0x7F,
    ]

    /// The decision for a paste of `text` to a program that set bracketed
    /// paste (mode 2004) or not. In a bracketed paste, the program takes
    /// the line ends and the control characters as text.
    public static func check(_ text: String, bracketed: Bool) -> Decision {
        var reasons: [Reason] = []
        let bytes = Data(text.utf8)
        if !bracketed {
            if bytes.contains(where: { $0 == 0x0A || $0 == 0x0D }) { reasons.append(.lineEnd) }
            if bytes.contains(where: isEditing) { reasons.append(.controlCharacter) }
        }
        // Bytes, as the library searches: a String compares whole
        // characters, and a combining mark after the `~` would hide it.
        if bytes.range(of: Data(endOfPaste.utf8)) != nil { reasons.append(.endOfPaste) }
        return reasons.isEmpty ? .safe : .ask(reasons)
    }

    /// Whether the program that reads a paste set bracketed paste. A tmux
    /// client turns mode 2004 on in the terminal at attach and keeps it on
    /// for every pane (tmux 3.8), then sends the paste without the frame to
    /// a pane that did not ask: so in a tab whose foreground program is
    /// tmux, its pane's flag decides (`tmuxPane`, from
    /// `#{bracket_paste_flag}`), and a pane it could not ask counts as
    /// without bracketed paste. `tmuxPane` is `.none` when tmux is not in
    /// front.
    public static func bracketed(terminal: Bool, tmuxPane: TmuxPane) -> Bool {
        switch tmuxPane {
        case .none: terminal
        case .known(let pane): terminal && pane
        case .unknown: false
        }
    }

    /// The tmux pane behind a tab's paste.
    public enum TmuxPane: Sendable, Equatable {
        /// No tmux client has the terminal.
        case none
        /// The active pane of the tab's tmux client set bracketed paste or not.
        case known(Bool)
        /// A tmux client has the terminal, but its server did not say.
        case unknown
    }

    /// A control character that edits a command line and that the encoder
    /// keeps; a tab is only a completion, and line ends have their own reason.
    static func isEditing(_ byte: UInt8) -> Bool {
        byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D && !stripped.contains(byte)
    }

    /// What the sheet shows of a paste.
    public struct Question: Sendable, Equatable {
        /// "Paste 3 lines?"
        public var title: String
        /// Why it asks, one sentence a reason.
        public var message: String
        /// The text's first lines, each cut at `width` characters, with the
        /// control characters as their visible pictures (␊ for a line feed
        /// in a line, ␛ for ESC), and "…" when more follows.
        public var preview: String
        /// The text's lines; a line end at the very end adds none.
        public var lines: Int
    }

    /// The question for a paste of `text` that asks for `reasons`.
    public static func question(for text: String, reasons: [Reason], previewLines: Int = 5, width: Int = 80)
        -> Question
    {
        let rows = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" })
        let lines = rows.last?.isEmpty == true ? max(rows.count - 1, 1) : rows.count
        var shown = rows.prefix(min(previewLines, lines)).map { row -> String in
            let visible = String(String.UnicodeScalarView(row.unicodeScalars.map(picture)))
            return visible.count > width ? String(visible.prefix(width - 1)) + "…" : visible
        }
        if lines > previewLines { shown.append("…") }
        let title = lines == 1 ? "Paste 1 line?" : "Paste \(lines) lines?"
        let message = reasons.map { reason in
            switch reason {
            case .lineEnd:
                "The program in this tab did not turn on bracketed paste, so each line end is a Return: "
                    + "the shell runs each line as it arrives."
            case .controlCharacter:
                "The text holds control characters that move, cut or yank in the command line."
            case .endOfPaste:
                "The text holds the end of a bracketed paste (ESC [201~), which is made to end the paste early "
                    + "and run what follows."
            }
        }.joined(separator: " ")
        return Question(title: title, message: message, preview: shown.joined(separator: "\n"), lines: lines)
    }

    /// A control character as its picture (U+2400 to U+241F, ␡ for DEL),
    /// so a hidden one shows in the preview.
    static func picture(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        case 0x09: scalar
        case 0..<0x20: Unicode.Scalar(0x2400 + scalar.value) ?? scalar
        case 0x7F: "\u{2421}"
        default: scalar
        }
    }
}
