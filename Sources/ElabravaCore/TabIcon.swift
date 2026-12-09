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
    }

    public var picture: Picture
    public var tint: RGB
    public var motion: Motion

    public init(_ picture: Picture, tint: RGB, motion: Motion = .still) {
        self.picture = picture
        self.tint = tint
        self.motion = motion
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

extension Tabs {
    /// The title while the tab's icon shows: the program status, the
    /// progress and the colour's square are in the icon, so only the
    /// connection's and the bell's marks stay before the title.
    public static func titleBesideIcon(_ programTitle: String, bell: Bool, connection: String?) -> String {
        title(programTitle, progress: nil, bell: bell, agent: nil, connection: connection)
    }
}
