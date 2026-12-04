import Darwin

/// Whether the program that reported a working or blocked status (OSC
/// 7501) has ended, also without shell integration: the process group that
/// had the terminal when the report came (`Pty.foregroundGroup`) holds no
/// process but the shell any more. That covers a job in its own group, a
/// program inside a nested shell (the inner shell's job is the group), a
/// shell without job control (the program is in the shell's own group), and
/// a program that reported and quit before the report was read. A program
/// that is only stopped (⌃Z) is still in its group, so its status stays.
public struct ForegroundWatch: Sendable, Equatable {
    /// The tab's shell.
    public let shell: pid_t
    /// The group that had the terminal at the last working or blocked
    /// report, until its program is gone.
    public private(set) var reporter: pid_t?

    public init(shell: pid_t) {
        self.shell = shell
    }

    /// A working or blocked report came while `group` had the terminal.
    public mutating func reported(foreground group: pid_t?) {
        if let group { reporter = group }
    }

    /// `members`, the processes in the reporter's group now
    /// (`ProcessGroup.members`): true, once, when none but the shell is left.
    public mutating func update(members: [pid_t]) -> Bool {
        guard reporter != nil, members.allSatisfy({ $0 == shell }) else { return false }
        reporter = nil
        return true
    }
}

/// The processes of a process group, from the kernel.
public enum ProcessGroup {
    public static func members(_ group: pid_t) -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 16)
        let filled = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), $0.baseAddress, Int32($0.count))
        }
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled) / MemoryLayout<pid_t>.stride).filter { $0 > 0 }
    }
}
