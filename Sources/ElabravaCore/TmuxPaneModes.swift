import Darwin
import Foundation

/// The local modes of the pane that a tmux client shows, for secure input.
/// tmux keeps its client's pty raw, so a password prompt in a pane (sudo,
/// ssh, gopass) shows only on the pane's own tty. tmux names that tty
/// (`#{pane_tty}` of `list-clients`), and its modes are read with
/// `tcgetattr` on a descriptor that is opened and closed again each time:
/// the app never holds a pane's tty open.
@MainActor
public final class TmuxPaneModes {
    /// Asks tmux for its clients and gives the answer back on the main
    /// actor, nil when tmux did not answer.
    public typealias Ask = (_ answer: @escaping @Sendable @MainActor ([Int32: TmuxTabs.Client]?) -> Void) -> Void

    private let ask: Ask
    private let interval: TimeInterval
    private let now: () -> TimeInterval
    private var known: [Int32: TmuxTabs.Client] = [:]
    private var asked: TimeInterval = -.infinity
    private var asking = false

    /// `ask` runs at most once in `interval` seconds, and never while an
    /// answer is still due: a move to another pane or window shows within
    /// that time, the modes of the same pane at once. A read never waits
    /// for tmux; it uses the clients of the last answer, and a failed ask
    /// keeps them.
    public init(
        interval: TimeInterval = 1, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        ask: @escaping Ask
    ) {
        self.ask = ask
        self.interval = interval
        self.now = now
    }

    /// The clients of the default server, asked off the main thread: a
    /// read comes with each output chunk and each secure input poll, and a
    /// tmux that hangs must not stop the keys.
    public convenience init(environment: [String: String]) {
        self.init { answer in
            Task.detached(priority: .utility) {
                let clients = TmuxTabs.program(environment: environment).flatMap {
                    TmuxTabs.clients(tmux: $0, environment: environment, timeout: 1)
                }
                await answer(clients)
            }
        }
    }

    /// The modes of the pane that the client with `pid` shows; nil when no
    /// client has that pid or its pane's tty cannot be read.
    public func localModes(ofClient pid: Int32) -> tcflag_t? {
        let time = now()
        if !asking, time - asked >= interval {
            asking = true
            asked = time
            ask { [weak self] clients in
                guard let self else { return }
                asking = false
                if let clients { known = clients }
            }
        }
        guard let tty = known[pid]?.paneTTY, tty.hasPrefix("/dev/") else { return nil }
        return Self.localModes(ofTTY: tty)
    }

    /// The local modes (`c_lflag`) of a terminal by its path.
    nonisolated static func localModes(ofTTY path: String) -> tcflag_t? {
        let fd = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var modes = termios()
        guard tcgetattr(fd, &modes) == 0 else { return nil }
        return modes.c_lflag
    }

    /// Whether the process `pid` runs tmux, by the name of its binary.
    public nonisolated static func isTmux(_ pid: pid_t) -> Bool {
        TmuxClient.executable(of: pid).map { ($0 as NSString).lastPathComponent == "tmux" } ?? false
    }
}
