import Foundation

/// `[tmux] reconnect`: what an ssh tab of `[tmux] tabs` does when ssh ends
/// with its own error.
public enum ReconnectMode: String, Sendable, CaseIterable {
    /// The tab waits: Return connects again, Escape closes it.
    case ask
    /// The app connects again by itself, at once when the network comes
    /// back or the Mac wakes, else after a growing wait.
    case auto
    /// The tab closes, as any tab whose program ended.
    case off
}

/// An ssh tab's connection (`[tmux] reconnect`): ssh exits with 255 for its
/// own errors (the connection was lost or refused), and with the remote
/// program's status otherwise. On 255 the tab stays, with tmux's session
/// still on the host, and the same command runs again in it: at Return, or
/// by itself on a schedule. Any other end closes the tab. Pure: the caller
/// gives the times (`systemUptime`) and carries out the actions.
public struct Reconnect: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// ssh runs, started at `since`.
        case connected(since: TimeInterval)
        /// Waits for Return or Escape.
        case lost
        /// Connects again by itself at `at`.
        case retrying(at: TimeInterval)
        /// The tab closes.
        case closed
    }

    /// What the caller does.
    public enum Action: Sendable, Equatable {
        /// Nothing changed.
        case nothing
        /// Close the tab.
        case close
        /// Run the command again in the tab: the state is `connected` now.
        case connect
        /// The state or its message changed: show it.
        case show
        /// The key goes to the program.
        case pass
        /// The key goes nowhere.
        case swallow
    }

    /// A key while the tab waits.
    public enum Key: Sendable, Equatable {
        case `return`, escape, other

        /// By its macOS key code: Return and the keypad's Enter, Escape.
        public init(keyCode: UInt16) {
            switch keyCode {
            case 0x24, 0x4C: self = .return
            case 0x35: self = .escape
            default: self = .other
            }
        }
    }

    /// ssh's own exit status: the connection was lost or never made.
    public static let sshError: Int32 = 255
    /// An attempt that ends sooner than this never reached the host's
    /// shell: it counts as a failed attempt, not as a new loss.
    public static let reached: TimeInterval = 10
    /// The waits before each attempt in `auto`, by the failed attempts
    /// before it; the last one repeats.
    public static let delays: [TimeInterval] = [2, 5, 10, 30, 60]
    /// `auto` gives up when this long passed since the loss, and waits as
    /// in `ask`.
    public static let limit: TimeInterval = 30 * 60

    /// The host, as the tab's messages name it.
    public let host: String
    public private(set) var mode: ReconnectMode
    public private(set) var state: State
    /// Failed attempts since the last loss.
    public private(set) var failures = 0
    /// When the connection was lost; nil before the first loss.
    private var lostAt: TimeInterval?
    /// The last attempt lasted long enough to have reached the host.
    private var lastReached = true
    /// `auto` passed `limit` and waits as `ask` does.
    public private(set) var gaveUp = false
    /// The waits of `auto`: `delays`, or a test's own.
    private let schedule: [TimeInterval]

    /// A tab whose ssh starts at `now`.
    public init(host: String, mode: ReconnectMode, at now: TimeInterval, schedule: [TimeInterval] = Reconnect.delays) {
        self.host = host
        self.mode = mode
        self.schedule = schedule
        state = .connected(since: now)
    }

    /// The tab waits for the connection: lost or retrying.
    public var waits: Bool {
        switch state {
        case .lost, .retrying: true
        case .connected, .closed: false
        }
    }

    /// The program ended at `now` with `status` (nil when a signal ended
    /// it).
    public mutating func ended(status: Int32?, at now: TimeInterval) -> Action {
        guard case .connected(let since) = state else { return .nothing }
        guard status == Self.sshError, mode != .off else {
            state = .closed
            return .close
        }
        lastReached = now - since >= Self.reached
        if lastReached || lostAt == nil {
            failures = 0
            lostAt = now
            gaveUp = false
        } else {
            failures += 1
        }
        return wait(at: now)
    }

    /// A key while the program does not run: Return connects, Escape
    /// closes, the rest go nowhere.
    public mutating func key(_ key: Key, at now: TimeInterval) -> Action {
        switch state {
        case .connected: return .pass
        case .closed: return .swallow
        case .lost, .retrying:
            switch key {
            case .return:
                // The person asked: the schedule and the limit start again.
                failures = 0
                lostAt = now
                gaveUp = false
                state = .connected(since: now)
                return .connect
            case .escape:
                state = .closed
                return .close
            case .other:
                return .swallow
            }
        }
    }

    /// The network became usable or the Mac woke: a retry goes at once.
    public mutating func networkReturned(at now: TimeInterval) -> Action {
        guard case .retrying = state else { return .nothing }
        state = .connected(since: now)
        return .connect
    }

    /// The clock moved: a retry that is due goes, else its countdown shows
    /// the seconds left.
    public mutating func tick(at now: TimeInterval) -> Action {
        guard case .retrying(let at) = state else { return .nothing }
        guard now >= at else { return .show }
        state = .connected(since: now)
        return .connect
    }

    /// `[tmux] reconnect` changed: a tab that waits follows the new mode.
    /// Turned off, a waiting tab waits for the person as in `ask`, so no
    /// tab closes under them.
    public mutating func apply(_ new: ReconnectMode, at now: TimeInterval) -> Action {
        guard new != mode else { return .nothing }
        mode = new
        guard waits else { return .nothing }
        return wait(at: now)
    }

    /// Waits as the mode says: `auto` retries after the delay for its
    /// failures, until `limit` since the loss; else the person decides.
    private mutating func wait(at now: TimeInterval) -> Action {
        let at = now + schedule[min(failures, schedule.count - 1)]
        if mode == .auto, !gaveUp, at - (lostAt ?? now) <= Self.limit {
            state = .retrying(at: at)
        } else {
            if mode == .auto { gaveUp = true }
            state = .lost
        }
        return .show
    }

    /// The mark before the tab's title: ⚠︎ while it waits for the person,
    /// ↻ while it retries.
    public var mark: String? {
        switch state {
        case .lost: "⚠︎"
        case .retrying: "↻"
        case .connected, .closed: nil
        }
    }

    /// The state as the control socket's `list` gives it.
    public var connection: String {
        switch state {
        case .connected: "connected"
        case .lost: "lost"
        case .retrying: "reconnecting"
        case .closed: "closed"
        }
    }

    /// The app's line in the terminal while the tab waits; nil while ssh
    /// runs.
    public func message(at now: TimeInterval) -> String? {
        let what =
            lastReached
            ? "Connection to \(host) lost (exit \(Self.sshError))."
            : "Could not connect to \(host) (exit \(Self.sshError))."
        switch state {
        case .lost:
            let limit = gaveUp ? " Gave up after \(Int(Self.limit / 60)) minutes." : ""
            return "[Elabrava] \(what)\(limit) Return: connect again · Escape or ⌘W: close"
        case .retrying(let at):
            let seconds = max(1, Int((at - now).rounded(.up)))
            return "[Elabrava] \(what) Reconnecting in \(seconds) s… Return: now · Escape or ⌘W: close"
        case .connected, .closed:
            return nil
        }
    }

    /// The app's line before an attempt.
    public var attemptMessage: String {
        failures == 0
            ? "[Elabrava] Connecting to \(host) again…" : "[Elabrava] Connecting to \(host) again (attempt \(failures + 1))…"
    }

    /// Written to the screen before the command runs again: leaves the
    /// alternate screen (only from it: on the primary screen the leave
    /// would put the cursor back over the history) and turns off the modes
    /// the last program may have left on (the mouse, focus reports,
    /// bracketed paste, a soft reset for the rest), so the new one starts
    /// as in a new tab, the history kept.
    public static func freshModes(alternate: Bool) -> String {
        (alternate ? "\u{1b}[?1049l" : "")
            + "\u{1b}[!p\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?1004l\u{1b}[?2004l"
    }

    /// One line of the app's in the terminal, dim, so it does not pass for
    /// the program's.
    public static func line(_ text: String) -> String {
        "\u{1b}[0;2m\(text)\u{1b}[0m"
    }
}

extension Tabs {
    /// The title with the connection's mark of an ssh tab (`Reconnect`)
    /// before the rest.
    public static func title(
        _ programTitle: String, progress: ProgressReport?, bell: Bool, agent: AgentReport?, connection: String?
    ) -> String {
        let rest = title(programTitle, progress: progress, bell: bell, agent: agent)
        guard let connection, !connection.isEmpty else { return rest }
        return "\(connection) \(rest)"
    }
}
