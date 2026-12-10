import Foundation

/// The icon at the end of a tab in the tab bar (`[tab_colors] icons`): the
/// tab's own look, as ⌘T's list gives its line (a host, a tmux session or
/// a shell, with `[tmux] picker`'s rules), in the tab's colour; over it the
/// program status and the progress, which leave the title while the icon
/// shows them.
public struct TabIcon: Sendable, Equatable {
    /// What is drawn.
    public enum Picture: Sendable, Equatable {
        case icon(PaletteIcon)
        /// A ring, filled from the top clockwise to `fraction` (0 to 1).
        case ring(Double)
    }

    /// How the picture moves (an SF Symbol's effect; other pictures stay still).
    public enum Motion: Sendable, Equatable {
        case still
        /// Pulses while the state lasts: a program at work.
        case pulse
        /// Bounces once when it comes: a state that waits for the person.
        case bounce
        /// Turns while the state lasts: a connection made again.
        case rotate
    }

    /// A small mark at the icon's top right corner.
    public enum Badge: Sendable, Equatable {
        /// How many of the tab's agents wait for the person, in a disk.
        case count(Int, RGB)
        /// A dot: the last command failed, or output came to a tab behind.
        case dot(RGB)
    }

    public var picture: Picture
    public var tint: RGB
    public var motion: Motion
    public var badge: Badge?

    public init(_ picture: Picture, tint: RGB, motion: Motion = .still, badge: Badge? = nil) {
        self.picture = picture
        self.tint = tint
        self.motion = motion
        self.badge = badge
    }

    /// What the tab is, for its look.
    public enum Subject: Sendable, Equatable {
        /// An ssh host: ⌘T's host tab, or the host the shell is on.
        case host(String)
        /// The tmux session the tab's client shows.
        case session(String)
        case shell
    }

    /// The tab's own look: the first of `rules` (`[tmux] picker`) that
    /// matches the subject (a session also by the layout rules, which match
    /// a layout's session), else the kind's own icon. The tint is the
    /// rule's colour, else the tab's colour (`[tab_colors]`, `ctl color`,
    /// OSC 6), else the kind's own.
    public static func look(of subject: Subject, rules: [TmuxPicker.Rule], color: RGB?, theme: Theme) -> TabIcon {
        let (rule, given): (TmuxPicker.Rule?, TmuxPicker.Look) =
            switch subject {
            case .host(let host): (rules.first { $0.matches(.host, [host]) }, TmuxPicker.hostLook)
            case .session(let session):
                (
                    rules.first { $0.matches(.session, [session]) } ?? rules.first { $0.matches(.layout, [session]) },
                    TmuxPicker.sessionLook
                )
            case .shell: (rules.first { $0.matches(.shell, ["shell"]) }, TmuxPicker.shellLook)
            }
        let tint = rule?.color?.resolved(in: theme) ?? color ?? (given.tint ?? .palette(7)).resolved(in: theme)
        return TabIcon(.icon(rule?.icon ?? given.icon), tint: tint)
    }

    /// The icon with the tab's state over `look`, the most urgent first: a
    /// program that waits for the person or failed, then the progress (a
    /// ring; work with no end pulses the look), then a program that is done,
    /// then one at work (the look pulses).
    public static func icon(_ look: TabIcon, agent: AgentReport?, progress: ProgressReport?, theme: Theme) -> TabIcon {
        let red = TabColors.Color.palette(1).resolved(in: theme)
        let green = TabColors.Color.palette(2).resolved(in: theme)
        let yellow = TabColors.Color.palette(3).resolved(in: theme)
        switch agent?.state {
        case .blocked?:
            let symbol =
                switch agent?.kind {
                case .question?: "questionmark.circle.fill"
                case .auth?: "key.fill"
                case .permission?, nil: "hand.raised.fill"
                }
            return TabIcon(.icon(.symbol(symbol)), tint: red, motion: .bounce)
        case .error?:
            return TabIcon(.icon(.symbol("exclamationmark.triangle.fill")), tint: red, motion: .bounce)
        default:
            break
        }
        if let progress, progress.state != .remove {
            let fraction = Double(progress.percent ?? 100) / 100
            switch progress.state {
            case .set: return TabIcon(.ring(fraction), tint: look.tint)
            case .pause: return TabIcon(.ring(fraction), tint: yellow)
            case .error: return TabIcon(.ring(fraction), tint: red)
            case .indeterminate, .remove: return TabIcon(look.picture, tint: look.tint, motion: .pulse)
            }
        }
        switch agent?.state {
        case .done?: return TabIcon(.icon(.symbol("checkmark.circle.fill")), tint: green, motion: .bounce)
        case .working?: return TabIcon(look.picture, tint: look.tint, motion: .pulse)
        default: return look
        }
    }
}

extension TabIcon {
    /// What the tab shows beside its program status and its progress.
    public struct Marks: Sendable, Equatable {
        /// An ssh tab's connection; nil for a tab that does not connect again.
        public var connection: Reconnect.State?
        /// The tab's records that wait for the person and were not seen:
        /// blocked, failed or done, the tab's own and its tmux panes'.
        public var waiting: [AgentReport]
        /// The exit status of the last command, when it failed.
        public var failed: Int32?
        /// Output came while the tab was behind the selected one.
        public var newOutput: Bool

        public init(
            connection: Reconnect.State? = nil, waiting: [AgentReport] = [], failed: Int32? = nil, newOutput: Bool = false
        ) {
            self.connection = connection
            self.waiting = waiting
            self.failed = failed
            self.newOutput = newOutput
        }

        /// The records of `watch` that `waiting` counts.
        public static func waiting(in watch: AgentStatusWatch) -> [AgentReport] {
            watch.entries.filter { !$0.seen && [.blocked, .error, .done].contains($0.report.state) }.map(\.report)
        }
    }

    /// `icon` with the marks over it: a lost connection goes over
    /// everything (a red symbol that bounces; one made again turns in
    /// yellow), since the tab's records are old then. The badge says,
    /// the first that holds: how many agents wait when more than one does
    /// (red when one is blocked or failed, else green), a failed command
    /// (a red dot), output in a tab behind (a dot in the theme's text
    /// colour).
    public static func marked(_ icon: TabIcon, _ marks: Marks, theme: Theme) -> TabIcon {
        let red = TabColors.Color.palette(1).resolved(in: theme)
        let green = TabColors.Color.palette(2).resolved(in: theme)
        let yellow = TabColors.Color.palette(3).resolved(in: theme)
        var icon = icon
        switch marks.connection {
        case .lost?: icon = TabIcon(.icon(.symbol(lostSymbol)), tint: red, motion: .bounce)
        case .retrying?: icon = TabIcon(.icon(.symbol(retryingSymbol)), tint: yellow, motion: .rotate)
        case .connected?, .closed?, nil: break
        }
        if marks.waiting.count > 1 {
            let urgent = marks.waiting.contains { $0.state == .blocked || $0.state == .error }
            icon.badge = .count(marks.waiting.count, urgent ? red : green)
        } else if marks.failed != nil {
            icon.badge = .dot(red)
        } else if marks.newOutput {
            icon.badge = .dot(theme.foreground)
        }
        return icon
    }

    public static let lostSymbol = "network.slash"
    public static let retryingSymbol = "arrow.triangle.2.circlepath"

    /// The tab's tooltip: one line for each thing the icon shows, the most
    /// urgent first; nil when it shows only the tab's look of a shell.
    /// `agent` is the record the icon shows, with the time it took its
    /// state; the tooltip says the clock's time, which does not go stale as
    /// "3 min ago" would.
    public static func tooltip(
        subject: Subject, agent: (report: AgentReport, since: Date)?, progress: ProgressReport?, marks: Marks
    ) -> String? {
        var lines: [String] = []
        switch marks.connection {
        case .lost?: lines.append("Connection lost: press Return to connect again")
        case .retrying?: lines.append("Connecting again")
        case .connected?, .closed?, nil: break
        }
        if let (report, since) = agent {
            let name = [report.app, report.title].first { !$0.isEmpty } ?? "Agent"
            var line = "\(name): \(Agents.state(report)) since \(since.formatted(date: .omitted, time: .shortened))"
            if !report.message.isEmpty { line += "\n\(report.message)" }
            lines.append(line)
        }
        if marks.waiting.count > 1 { lines.append("\(marks.waiting.count) agents wait for you") }
        if let progress, progress.state != .remove {
            let percent = progress.percent.map { " \($0)%" } ?? ""
            switch progress.state {
            case .set: lines.append("Progress\(percent)")
            case .pause: lines.append("Paused\(percent)")
            case .error: lines.append("Failed\(percent)")
            case .indeterminate: lines.append("In progress")
            case .remove: break
            }
        }
        if let failed = marks.failed { lines.append("The last command failed (exit \(failed))") }
        if marks.newOutput { lines.append("New output") }
        switch subject {
        case .host(let host): lines.append("Host: \(host)")
        case .session(let session): lines.append("tmux session: \(session)")
        case .shell: break
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Whether output that changed `changed` counts as new output for a tab
    /// of `rows` rows: a change of only the first or the last row does not,
    /// as a status bar's clock (tmux's) redraws there by itself.
    public static func isNewOutput(_ changed: Terminal.Changed, rows: Int) -> Bool {
        switch changed {
        case .none: false
        case .all: true
        case .rows(let changed): changed.contains { $0 > 0 && $0 < rows - 1 }
        }
    }
}

extension Tabs {
    /// The title while the tab's icon shows: the program status, the
    /// progress and the colour's square are in the icon, so only the
    /// connection's and the bell's marks stay before the title.
    public static func titleBesideIcon(_ programTitle: String, bell: Bool, connection: String?) -> String {
        title(programTitle, progress: nil, bell: bell, agent: nil, connection: connection)
    }
}
