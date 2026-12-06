import Foundation

/// One view of the program status records of every tab (OSC 7501 and
/// `status`): Window › Agents… (the command palette's view), the menu bar's
/// item and the control socket's `agents`. A record of a tmux pane is
/// named by its window ("Main: 2 claude"), else by its tab's title.
public enum Agents {
    /// One record, with the tab it lives in and where it came from.
    public struct Agent: Sendable, Equatable {
        public var tab: Int
        /// The tab's title as the tab bar shows it, without marks.
        public var tabTitle: String
        /// The tmux pane it came for (`status` with `pane`, or OSC 7502);
        /// nil for the tab's own.
        public var pane: String?
        /// The ssh host whose tmux has the pane, for a host's tab; nil for
        /// a pane of the default server here.
        public var host: String?
        /// The pane's window, once tmux named it.
        public var window: TmuxWindows.Window?
        public var report: AgentReport
        /// When it took its state, on the clock of `AgentStatusWatch.receive`.
        public var since: TimeInterval
        /// A pane's done or error record the person has seen
        /// (`AgentStatusWatch.shown`): listed, not counted.
        public var seen: Bool

        public init(
            tab: Int, tabTitle: String, pane: String? = nil, host: String? = nil, window: TmuxWindows.Window? = nil,
            report: AgentReport, since: TimeInterval, seen: Bool = false
        ) {
            self.tab = tab
            self.tabTitle = tabTitle
            self.pane = pane
            self.host = host
            self.window = window
            self.report = report
            self.since = since
            self.seen = seen
        }

        /// Where it is: the pane's window ("Main: 2 claude", with the host
        /// after it for a host's pane: "Main: 2 claude (death-star)"), the
        /// tab's title and the pane while tmux has not named it ("Main
        /// %3"), or the tab's title. The window's name is cleaned as program
        /// text.
        public var place: String {
            if let window {
                let title = ProgramText.cleaned(window.title)
                return host.map { "\(title) (\($0))" } ?? title
            }
            guard let pane else { return tabTitle }
            return "\(tabTitle) \(pane)"
        }

        /// What it says: its state ("asks for permission", "working 40%"),
        /// its name (title, else app) and its message, parted by " · ".
        public var detail: String {
            let name = [report.title, report.app].first { !$0.isEmpty } ?? ""
            return [Agents.state(report), name, report.message].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    /// The records of one tab, as `Agent`s; `host` for a host's tab,
    /// whose panes are the host's.
    public static func agents(tab: Int, title: String, host: String? = nil, watch: AgentStatusWatch) -> [Agent] {
        watch.entries.map {
            Agent(
                tab: tab, tabTitle: title, pane: $0.pane, host: $0.pane == nil ? nil : host, report: $0.report,
                since: $0.since, seen: $0.seen)
        }
    }

    /// A pane's key among the windows tmux named: the pane, after its host
    /// for a host's pane, since two servers can both have `%3`.
    public static func windowKey(pane: String, host: String?) -> String {
        host.map { "\($0) \(pane)" } ?? pane
    }

    /// The order of the view: blocked, then error, then working, then
    /// done, then idle; the latest change first among equals; then by tab,
    /// pane and id, so the order is the same each time.
    public static func sorted(_ agents: [Agent]) -> [Agent] {
        agents.sorted { a, b in
            if a.report.urgency != b.report.urgency { return a.report.urgency > b.report.urgency }
            if a.since != b.since { return a.since > b.since }
            return (a.tab, a.pane ?? "", a.report.id) < (b.tab, b.pane ?? "", b.report.id)
        }
    }

    /// The records the view and the menu bar list: every one, an idle one
    /// (a program at rest that needs nothing) last and dimmed (`items`).
    /// The menu bar's count leaves idle out (`summary`).
    public static func active(_ agents: [Agent]) -> [Agent] { sorted(agents) }

    /// A state as a line says it.
    public static func state(_ report: AgentReport) -> String {
        switch (report.state, report.kind) {
        case (.blocked, .permission?): "asks for permission"
        case (.blocked, .question?): "asks a question"
        case (.blocked, .auth?): "needs a login"
        case (.blocked, nil): "needs you"
        case (.working, _): report.percent.map { "working \($0)%" } ?? "working"
        case (.done, _): "done"
        case (.error, _): "error"
        case (.idle, _), (.clear, _): "idle"
        }
    }

    /// How long ago, in the largest whole unit: "now" under 5 seconds,
    /// then "12 s ago", "3 min ago", "2 h ago", "4 d ago".
    public static func ago(_ seconds: TimeInterval) -> String {
        let seconds = Int(max(seconds, 0))
        switch seconds {
        case ..<5: return "now"
        case ..<60: return "\(seconds) s ago"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }

    /// The id of the line that says no program reports.
    public static let noneID = "agent:none"
    public static let noneTitle = "No agents report a status"
    public static let placeholder = "Find an agent by its place, name, state or message"

    /// The view's lines, one per agent in its order (`active`): the mark
    /// and the place, the detail, and how long ago it took its state on
    /// the right; an idle agent's line dimmed. With no agent, one line that
    /// says so.
    public static func items(_ agents: [Agent], now: TimeInterval) -> [PaletteItem] {
        guard !agents.isEmpty else { return [PaletteItem(id: noneID, title: noneTitle)] }
        return agents.enumerated().map { number, agent in
            let report = agent.report
            let keywords = [report.app, report.title, report.message, report.state.rawValue, agent.tabTitle, agent.pane ?? ""]
            return PaletteItem(
                id: "agent:\(number)", title: [report.mark, agent.place].filter { !$0.isEmpty }.joined(separator: " "),
                detail: agent.detail, shortcut: ago(now - agent.since), keywords: keywords.filter { !$0.isEmpty },
                dimmed: report.state == .idle)
        }
    }

    /// The agent of a line's id; nil for the empty line and for another id.
    public static func agent(_ id: String, in agents: [Agent]) -> Agent? {
        guard id.hasPrefix("agent:"), let number = Int(id.dropFirst("agent:".count)), agents.indices.contains(number)
        else { return nil }
        return agents[number]
    }

    /// The text of the menu bar's item: the count of each state with its
    /// mark, the most urgent first ("✋ 2 ● 1"); nil, and no item, with no
    /// agent. Every kind of blocked counts under ✋. A record already seen
    /// is not counted.
    public static func summary(_ agents: [Agent]) -> String? {
        let states: [(AgentReport.State, String)] = [(.blocked, "✋"), (.error, "❗"), (.working, "●"), (.done, "✓")]
        let counts = states.compactMap { state, mark -> String? in
            let count = agents.count { !$0.seen && $0.report.state == state }
            return count > 0 ? "\(mark) \(count)" : nil
        }
        return counts.isEmpty ? nil : counts.joined(separator: " ")
    }

    /// The longest detail a menu item shows, in characters.
    static let menuDetail = 60

    /// A menu item's title for a line of `items`: the title, the detail
    /// (cut to `menuDetail` with "…") and the time, parted by " — ".
    public static func menuTitle(_ item: PaletteItem) -> String {
        let detail = item.detail.count > menuDetail ? item.detail.prefix(menuDetail - 1) + "…" : item.detail
        return [item.title, detail, item.shortcut].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// The tmux command that shows a record's `pane`: its window (the pane
    /// names it while tmux has not) becomes its session's current one, and
    /// the pane its window's active one. Nil for a tab's own record.
    public static func arguments(showing pane: String?, window: TmuxWindows.Window?) -> [String]? {
        guard let pane else { return nil }
        return TmuxPaneSearch.selecting(pane: pane, window: window?.target ?? pane)
    }

    /// The agents with their panes' windows, from tmux's lists of panes,
    /// keyed by `windowKey`.
    public static func named(_ agents: [Agent], windows: [String: TmuxWindows.Window]) -> [Agent] {
        agents.map { agent in
            var agent = agent
            agent.window = agent.pane.flatMap { windows[windowKey(pane: $0, host: agent.host)] }
            return agent
        }
    }

    /// What the control socket's `agents` gives: every record of every tab,
    /// idle ones too, in the view's order, each with its tab, its pane, its
    /// host and window (null for none), its place, the record as `list` gives it,
    /// the whole seconds since it took its state and whether it was seen.
    public static func json(_ agents: [Agent], now: TimeInterval) -> JSON {
        .object([
            "agents": .array(
                sorted(agents).map { agent in
                    var object = agent.report.json.object ?? [:]
                    object["tab"] = .int(agent.tab)
                    object["tab_title"] = .string(agent.tabTitle)
                    object["pane"] = agent.pane.map(JSON.string) ?? .null
                    object["host"] = agent.host.map(JSON.string) ?? .null
                    object["window"] = agent.window.map { .string(ProgramText.cleaned($0.title)) } ?? .null
                    object["place"] = .string(agent.place)
                    object["seconds"] = .int(Int(max(now - agent.since, 0)))
                    object["seen"] = .bool(agent.seen)
                    return .object(object)
                })
        ])
    }

    /// Where a notification of a record came from, kept in the
    /// notification, so a click on it shows that tab and pane.
    public struct Place: Sendable, Equatable {
        public var tab: Int
        public var pane: String?
        /// The token of the permission request (`PermissionAsks`) the
        /// notification's Allow and Deny answer; nil for another notice.
        public var ask: String?

        public init(tab: Int, pane: String? = nil, ask: String? = nil) {
            self.tab = tab
            self.pane = pane
            self.ask = ask
        }

        static let tabKey = "elabrava.agent.tab"
        static let paneKey = "elabrava.agent.pane"
        static let askKey = "elabrava.agent.ask"

        /// As a notification's user info keeps it.
        public var userInfo: [String: Any] {
            var info: [String: Any] = [Self.tabKey: tab]
            if let pane { info[Self.paneKey] = pane }
            if let ask { info[Self.askKey] = ask }
            return info
        }

        /// From a notification's user info; nil for another notification.
        public init?(userInfo: [AnyHashable: Any]) {
            guard let tab = userInfo[Self.tabKey] as? Int else { return nil }
            self.init(tab: tab, pane: userInfo[Self.paneKey] as? String, ask: userInfo[Self.askKey] as? String)
        }
    }
}
