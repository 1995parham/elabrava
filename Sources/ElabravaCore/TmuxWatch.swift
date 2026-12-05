import Foundation

/// `[tmux] follow` and `[tmux] notify`: what changed on tmux's default
/// server since the last look, from one `list-windows -a` every few
/// seconds. A session that appears and no client shows gets a tab; a
/// window whose bell, activity or silence flag comes on gets a
/// notification that names it.
public enum TmuxWatch {
    /// A window of the server, with its session's state and its alerts.
    public struct Window: Sendable, Equatable {
        public var session: String
        public var index: Int
        public var name: String
        /// A client shows the session.
        public var attached: Bool
        public var alerts: Set<Alert>

        public init(session: String, index: Int, name: String, attached: Bool, alerts: Set<Alert> = []) {
            self.session = session
            self.index = index
            self.name = name
            self.attached = attached
            self.alerts = alerts
        }

        /// As the palette names it (`TmuxWindows.items`).
        public var title: String { ProgramText.cleaned("\(session): \(index) \(name)") }
    }

    /// tmux sets a window's flag only while the window is not its session's
    /// current one, and takes it away when the window is shown.
    /// `monitor-bell` is on by default; `monitor-activity` and
    /// `monitor-silence` are tmux options to turn on.
    public enum Alert: String, Sendable, CaseIterable {
        case bell, activity, silence

        /// The notification's text.
        public var text: String {
            switch self {
            case .bell: "The window rang the bell."
            case .activity: "The window has new output."
            case .silence: "The window is silent."
            }
        }
    }

    static let format = [
        "#{session_name}", "#{window_index}", "#{window_name}", "#{session_attached}", "#{window_bell_flag}",
        "#{window_activity_flag}", "#{window_silence_flag}",
    ].joined(separator: TmuxBindings.separator)

    /// Every window of the server; empty when no server runs and when tmux
    /// fails or does not answer, which a look takes alike (no look).
    public static func read(tmux: String, environment: [String: String], server: String? = nil) -> [Window] {
        parse(
            TmuxTabs.lines(
                tmux: tmux, ["list-windows", "-a", "-F", format], environment: environment, server: server, timeout: 2) ?? [])
    }

    static func parse(_ lines: [String]) -> [Window] {
        lines.compactMap { line in
            let parts = line.components(separatedBy: TmuxBindings.separator)
            guard parts.count == 7, !parts[0].isEmpty, let index = Int(parts[1]) else { return nil }
            var alerts: Set<Alert> = []
            for (alert, flag) in zip(Alert.allCases, parts[4...6]) where flag == "1" { alerts.insert(alert) }
            return Window(session: parts[0], index: index, name: parts[2], attached: (Int(parts[3]) ?? 0) > 0, alerts: alerts)
        }
    }

    /// What one look found.
    public struct Changes: Sendable, Equatable {
        /// New sessions that no client shows, in tmux's order: a tab each.
        public var sessions: [String] = []
        /// Windows whose flag came on since the last look.
        public var alerts: [(window: Window, alert: Alert)] = []

        public static func == (a: Changes, b: Changes) -> Bool {
            a.sessions == b.sessions
                && a.alerts.map { "\($0.window.title) \($0.alert)" }
                    == b.alerts.map { "\($0.window.title) \($0.alert)" }
        }
    }

    /// The server as the last look found it. The first look only learns
    /// it: a session or a flag from before Elabrava looked is not new.
    public struct State: Sendable {
        private var sessions: Set<String>?
        /// Sessions that appeared at the last look with no client. A tab
        /// opens for one only when it still has none at the next look: a
        /// tab that ⌘T opens, or tmuxp's layout, attaches a moment after
        /// the session is made.
        private var waiting: Set<String> = []
        private var flags: Set<String>?

        public init() {}

        public mutating func look(_ windows: [Window]) -> Changes {
            var order: [String] = []
            var attached: Set<String> = []
            for window in windows {
                if !order.contains(window.session) { order.append(window.session) }
                if window.attached { attached.insert(window.session) }
            }
            let flagged = Set(windows.flatMap { window in window.alerts.map { Self.key(window, $0) } })
            defer {
                sessions = Set(order)
                flags = flagged
            }
            guard let known = sessions, let before = flags else { return Changes() }
            var changes = Changes()
            changes.sessions = order.filter { waiting.contains($0) && !attached.contains($0) }
            waiting = Set(order.filter { !known.contains($0) && !attached.contains($0) })
            for window in windows {
                for alert in Alert.allCases where window.alerts.contains(alert) && !before.contains(Self.key(window, alert)) {
                    changes.alerts.append((window, alert))
                }
            }
            return changes
        }

        private static func key(_ window: Window, _ alert: Alert) -> String {
            [alert.rawValue, window.session, String(window.index)].joined(separator: TmuxBindings.separator)
        }
    }
}
