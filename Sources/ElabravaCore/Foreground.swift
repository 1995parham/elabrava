import Darwin

/// Which program has the terminal: the pty's foreground process group
/// (`Pty.foregroundGroup`). The shell leads its own group; a program it
/// starts as a job gets a group of its own and the terminal with it, and
/// the shell takes the terminal back when the program ends. That tells that
/// a program ended also without shell integration.
public struct ForegroundWatch: Sendable, Equatable {
    /// The shell's group: its pid, as it leads the session.
    public let shell: pid_t
    /// Another group had the terminal when it was last read.
    private var away = false

    public init(shell: pid_t) {
        self.shell = shell
    }

    /// The foreground group read now; nil when it could not be read. True
    /// when the shell has the terminal again after another group had it:
    /// the program that ran is gone.
    public mutating func update(_ group: pid_t?) -> Bool {
        guard let group else { return false }
        guard group == shell else {
            away = true
            return false
        }
        defer { away = false }
        return away
    }
}
