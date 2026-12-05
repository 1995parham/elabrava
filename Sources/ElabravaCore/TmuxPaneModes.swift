import Darwin
import Foundation

/// The local modes of the pane that a tmux client shows, for secure input.
/// tmux keeps its client's pty raw, so a password prompt in a pane (sudo,
/// ssh, gopass) shows only on the pane's own tty. tmux names that tty
/// (`#{pane_tty}` of `list-clients`), and its modes are read with
/// `tcgetattr` on a descriptor that is opened and closed again each time:
/// the app never holds a pane's tty open.
public final class TmuxPaneModes {
    private let clients: () -> [Int32: TmuxTabs.Client]
    private let interval: TimeInterval
    private let now: () -> TimeInterval
    private var known: [Int32: TmuxTabs.Client] = [:]
    private var asked: TimeInterval = -.infinity

    /// `clients` asks tmux, at most once in `interval` seconds: a move to
    /// another pane or window shows within that time, the modes of the same
    /// pane at once.
    public init(
        interval: TimeInterval = 1, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        clients: @escaping () -> [Int32: TmuxTabs.Client]
    ) {
        self.clients = clients
        self.interval = interval
        self.now = now
    }

    /// The modes of the pane that the client with `pid` shows; nil when no
    /// client has that pid or its pane's tty cannot be read.
    public func localModes(ofClient pid: Int32) -> tcflag_t? {
        let time = now()
        if time - asked >= interval {
            known = clients()
            asked = time
        }
        guard let tty = known[pid]?.paneTTY, tty.hasPrefix("/dev/") else { return nil }
        return Self.localModes(ofTTY: tty)
    }

    /// The local modes (`c_lflag`) of a terminal by its path.
    static func localModes(ofTTY path: String) -> tcflag_t? {
        let fd = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var modes = termios()
        guard tcgetattr(fd, &modes) == 0 else { return nil }
        return modes.c_lflag
    }

    /// Whether the process `pid` runs tmux, by the name of its binary.
    public static func isTmux(_ pid: pid_t) -> Bool {
        TmuxClient.executable(of: pid).map { ($0 as NSString).lastPathComponent == "tmux" } ?? false
    }
}
