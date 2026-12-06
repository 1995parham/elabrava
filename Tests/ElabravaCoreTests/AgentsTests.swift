import Foundation
import Testing

@testable import ElabravaCore

/// One view of every tab's program status records (`Agents`), and what the
/// records keep for it: the pane they came for and when they took their state.
@Suite struct AgentsTests {
    private func watch(_ reports: [(AgentReport, String?, TimeInterval)]) -> AgentStatusWatch {
        var watch = AgentStatusWatch()
        for (report, pane, time) in reports { _ = watch.receive(report, pane: pane, at: time, inFront: true, notify: false) }
        return watch
    }

    // MARK: The records

    @Test func eachPaneKeepsItsOwnRecords() {
        let watch = watch([
            (AgentReport(.working, app: "claude-code"), "%1", 0), (AgentReport(.blocked, app: "claude-code"), "%2", 1),
            (AgentReport(.done, app: "cargo"), nil, 2),
        ])
        #expect(watch.entries.map(\.pane) == [nil, "%1", "%2"])
        #expect(watch.entries.map(\.report.state) == [.done, .working, .blocked])
        #expect(watch.current?.state == .blocked)
        // A clear reaches only its own pane.
        var cleared = watch
        _ = cleared.receive(AgentReport(.clear), pane: "%1", at: 3, inFront: true, notify: false)
        #expect(cleared.entries.map(\.pane) == [nil, "%2"])
        _ = cleared.receive(AgentReport(.clear), at: 4, inFront: true, notify: false)
        #expect(cleared.entries.map(\.pane) == ["%2"])
    }

    @Test func anAncestorsAppIsTakenInTheSamePaneOnly() {
        let watch = watch([
            (AgentReport(.working, app: "deploy"), nil, 0), (AgentReport(.working, id: "db"), "%1", 1),
            (AgentReport(.working, app: "terraform"), "%1", 2), (AgentReport(.working, id: "db"), nil, 3),
        ])
        #expect(watch.entries.map(\.report.app) == ["deploy", "deploy", "terraform", "terraform"])
    }

    @Test func aRecordKeepsTheTimeItTookItsState() {
        var watch = watch([(AgentReport(.working, percent: 10), nil, 5)])
        _ = watch.receive(AgentReport(.working, percent: 50, message: "tests"), at: 9, inFront: true, notify: false)
        #expect(watch.entries.first?.since == 5)
        _ = watch.receive(AgentReport(.blocked, kind: .permission), at: 12, inFront: true, notify: false)
        #expect(watch.entries.first?.since == 12)
        // The same report again changes nothing.
        #expect(!watch.receive(AgentReport(.blocked, kind: .permission), at: 20, inFront: true, notify: false).changed)
        #expect(watch.entries.first?.since == 12)
    }

    @Test func aNoticeNamesItsPane() {
        var watch = AgentStatusWatch()
        let change = watch.receive(AgentReport(.blocked, kind: .question), pane: "%7", at: 0, inFront: false, notify: true)
        #expect(change.notice?.pane == "%7")
        #expect(watch.receive(AgentReport(.done), at: 10, inFront: false, notify: true).notice?.pane == nil)
    }

    @Test func thePanesTmuxNoLongerHasLoseTheirRecords() {
        var watch = watch([
            (AgentReport(.working), "%1", 0), (AgentReport(.blocked), "%2", 1), (AgentReport(.done), nil, 2),
        ])
        let pruned = watch.keepPanes(["%2", "%9"])
        #expect(pruned)
        #expect(watch.entries.map(\.pane) == [nil, "%2"])
        let again = watch.keepPanes(["%2"])
        #expect(!again)
    }

    @Test func recordsEndWhenTheProgramEnds() {
        var watch = watch([
            (AgentReport(.working), nil, 0), (AgentReport(.done, id: "a"), nil, 1), (AgentReport(.blocked), "%4", 2),
        ])
        let ended = watch.programEnded()
        #expect(ended)
        // The pane's program is not in the tab's group: its record stays.
        #expect(Agents.active(Agents.agents(tab: 1, title: "zsh", watch: watch)).map(\.report.state) == [.blocked, .done])
        let prompt = watch.promptStarted()
        #expect(prompt)
        #expect(Agents.active(Agents.agents(tab: 1, title: "zsh", watch: watch)).map(\.report.state) == [.done])
        let shown = watch.shown()
        #expect(shown)
        #expect(Agents.active(Agents.agents(tab: 1, title: "zsh", watch: watch)).isEmpty)
    }

    @Test func aPanesFinishedAgentStaysListedOnceSeen() {
        var watch = watch([
            (AgentReport(.done, app: "claude-code"), "%3", 0), (AgentReport(.error), "%5", 1),
            (AgentReport(.done, id: "own"), nil, 2),
        ])
        #expect(watch.waitsToBeShown)
        let shown = watch.shown()
        #expect(shown)
        // The tab's own done record goes; the panes' stay, seen.
        #expect(watch.entries.map(\.pane) == ["%3", "%5"])
        #expect(watch.entries.map(\.seen) == [true, true])
        #expect(!watch.waitsToBeShown)
        // Seen records are not the tab's status, nor counted, but listed.
        #expect(watch.current == nil)
        let agents = Agents.agents(tab: 1, title: "Main", watch: watch)
        #expect(Agents.active(agents).map(\.pane) == ["%3", "%5"].reversed())
        #expect(Agents.summary(agents) == nil)
        #expect(Agents.json(agents, now: 5)["agents"]?.array?.first?["seen"] == .bool(true))
        let again = watch.shown()
        #expect(!again)
        // A new report is news again; a clear or a closed pane takes it away.
        _ = watch.receive(AgentReport(.done, app: "claude-code"), pane: "%3", at: 9, inFront: true, notify: false)
        #expect(watch.entries.first { $0.pane == "%3" }?.seen == false)
        #expect(watch.current?.state == .done)
        _ = watch.receive(AgentReport(.clear), pane: "%3", at: 10, inFront: true, notify: false)
        let pruned = watch.keepPanes(["%3"])
        #expect(pruned)
        #expect(watch.entries.isEmpty)
    }

    // MARK: The lines

    private let main2 = TmuxWindows.Window(session: "Main", index: 2, name: "claude", folder: "")

    private func agent(
        _ report: AgentReport, tab: Int = 1, title: String = "~/src", pane: String? = nil, since: TimeInterval = 0
    ) -> Agents.Agent {
        Agents.Agent(tab: tab, tabTitle: title, pane: pane, report: report, since: since)
    }

    @Test func theMostUrgentComeFirstThenTheLatest() {
        let agents = [
            agent(AgentReport(.done, id: "d"), since: 9), agent(AgentReport(.working, id: "w1"), since: 1),
            agent(AgentReport(.idle, id: "i"), since: 10), agent(AgentReport(.working, id: "w2"), since: 5),
            agent(AgentReport(.error, id: "e"), since: 0), agent(AgentReport(.blocked, id: "b"), tab: 2, since: 0),
        ]
        #expect(Agents.sorted(agents).map(\.report.id) == ["b", "e", "w2", "w1", "d", "i"])
        #expect(Agents.active(agents).map(\.report.id) == ["b", "e", "w2", "w1", "d", "i"])
    }

    @Test func anIdleAgentIsListedLastAndDimmed() {
        let agents = Agents.active([
            agent(AgentReport(.idle, app: "claude-code"), pane: "%2", since: 50),
            agent(AgentReport(.done, app: "cargo"), since: 10),
        ])
        let items = Agents.items(agents, now: 60)
        #expect(items.map(\.title) == ["✓ ~/src", "~/src %2"])
        #expect(items.map(\.detail) == ["done · cargo", "idle · claude-code"])
        #expect(items.map(\.dimmed) == [false, true])
        // The menu bar's count leaves it out; alone, there is no item.
        #expect(Agents.summary(agents) == "✓ 1")
        #expect(Agents.summary([agents[1]]) == nil)
    }

    @Test func eachStateSaysWhatItNeeds() {
        #expect(Agents.state(AgentReport(.blocked, kind: .permission)) == "asks for permission")
        #expect(Agents.state(AgentReport(.blocked, kind: .question)) == "asks a question")
        #expect(Agents.state(AgentReport(.blocked, kind: .auth)) == "needs a login")
        #expect(Agents.state(AgentReport(.blocked)) == "needs you")
        #expect(Agents.state(AgentReport(.working, percent: 40)) == "working 40%")
        #expect(Agents.state(AgentReport(.working)) == "working")
        #expect(Agents.state(AgentReport(.done)) == "done")
        #expect(Agents.state(AgentReport(.error)) == "error")
        #expect(Agents.state(AgentReport(.idle)) == "idle")
    }

    @Test func agoIsInTheLargestWholeUnit() {
        #expect(Agents.ago(0) == "now")
        #expect(Agents.ago(-3) == "now")
        #expect(Agents.ago(4.9) == "now")
        #expect(Agents.ago(12) == "12 s ago")
        #expect(Agents.ago(185) == "3 min ago")
        #expect(Agents.ago(7300) == "2 h ago")
        #expect(Agents.ago(4 * 86400 + 10) == "4 d ago")
    }

    @Test func aLineHasTheMarkThePlaceTheDetailAndTheTime() {
        let blocked = agent(
            AgentReport(.blocked, kind: .permission, app: "claude-code", message: "Edit main.swift?"), title: "Main",
            pane: "%3", since: 100)
        var named = blocked
        named.window = main2
        let items = Agents.items(
            [named, blocked, agent(AgentReport(.working, percent: 40, title: "Build"), since: 290)], now: 300)
        #expect(items.map(\.title) == ["✋ Main: 2 claude", "✋ Main %3", "● ~/src"])
        #expect(items[0].detail == "asks for permission · claude-code · Edit main.swift?")
        #expect(items[0].shortcut == "3 min ago")
        #expect(items[2].detail == "working 40% · Build")
        #expect(items[2].shortcut == "10 s ago")
        #expect(items[0].keywords == ["claude-code", "Edit main.swift?", "blocked", "Main", "%3"])
        #expect(Agents.agent(items[1].id, in: [named, blocked])?.pane == "%3")
        // The query finds a line by its place, its name or its message.
        #expect(Palette.rank(items, query: "build").map(\.item.title) == ["● ~/src"])
        #expect(Palette.rank(items, query: "main 2").first?.item.title == "✋ Main: 2 claude")
    }

    @Test func noAgentIsOneLineThatPicksNothing() {
        let items = Agents.items([], now: 0)
        #expect(items == [PaletteItem(id: Agents.noneID, title: "No agents report a status")])
        #expect(Agents.agent(Agents.noneID, in: []) == nil)
        #expect(Agents.agent("agent:3", in: [agent(AgentReport(.done))]) == nil)
        #expect(Agents.agent("tab:0", in: [agent(AgentReport(.done))]) == nil)
    }

    @Test func persianTextKeepsItsJoinerAndLosesInvisibleMarks() {
        let report = AgentReport(.done, title: "دستیار\u{202E}", message: "می\u{200C}خواهم")
        var persian = agent(report, title: "پروژه", pane: "%1")
        persian.window = TmuxWindows.Window(session: "کار\u{200B}", index: 1, name: "نو\u{200C}شتن", folder: "")
        let item = Agents.items([persian], now: 0)[0]
        #expect(item.title == "✓ کار: 1 نو\u{200C}شتن")
        #expect(item.detail == "done · دستیار · می\u{200C}خواهم")
        #expect(Palette.rank([item], query: "میخواهم").count == 1)
    }

    @Test func theMenuBarCountsEachStateAndHidesWithNone() {
        let agents = [
            agent(AgentReport(.blocked, kind: .question)), agent(AgentReport(.blocked)), agent(AgentReport(.working)),
            agent(AgentReport(.done)),
        ]
        #expect(Agents.summary(agents) == "✋ 2 ● 1 ✓ 1")
        #expect(Agents.summary([agent(AgentReport(.error))]) == "❗ 1")
        #expect(Agents.summary([]) == nil)
        let long = PaletteItem(
            id: "agent:0", title: "✋ Main: 2 claude", detail: String(repeating: "a", count: 80), shortcut: "now")
        #expect(Agents.menuTitle(long) == "✋ Main: 2 claude — " + String(repeating: "a", count: 59) + "… — now")
        #expect(Agents.menuTitle(PaletteItem(id: Agents.noneID, title: Agents.noneTitle)) == "No agents report a status")
    }

    @Test func aPaneIsShownByItsWindowThenItself() {
        #expect(
            Agents.arguments(showing: "%3", window: main2) == ["select-window", "-t", "=Main:2", ";", "select-pane", "-t", "%3"])
        #expect(Agents.arguments(showing: "%3", window: nil) == ["select-window", "-t", "%3", ";", "select-pane", "-t", "%3"])
        #expect(Agents.arguments(showing: nil, window: main2) == nil)
        let named = Agents.named([agent(AgentReport(.done), pane: "%3"), agent(AgentReport(.done))], windows: ["%3": main2])
        #expect(named.map(\.window) == [main2, nil])
    }

    @Test func aHostsPaneIsNamedByItsOwnServer() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.done, app: "claude-code"), pane: "%3", at: 0, inFront: true, notify: false)
        _ = watch.receive(AgentReport(.working), at: 1, inFront: true, notify: false)
        // A host's tab gives its panes the host; the tab's own record has none.
        let agents = Agents.agents(tab: 2, title: "death-star", host: "death-star", watch: watch)
        #expect(agents.map(\.host) == [nil, "death-star"])
        #expect(Agents.windowKey(pane: "%3", host: "death-star") == "death-star %3")
        #expect(Agents.windowKey(pane: "%3", host: nil) == "%3")
        // The same pane id here is another pane.
        let work = TmuxWindows.Window(session: "Work", index: 0, name: "zsh", folder: "")
        let named = Agents.named(agents, windows: ["%3": work, "death-star %3": main2])
        #expect(named.map(\.window) == [nil, main2])
        #expect(named[1].place == "Main: 2 claude (death-star)")
        #expect(Agents.agents(tab: 2, title: "death-star", host: "death-star", watch: watch)[1].place == "death-star %3")
        let json = Agents.json(named, now: 5)["agents"]?.array ?? []
        #expect(json.map { $0["host"] } == [.null, .string("death-star")])
    }

    @Test func theSocketGivesEveryRecordWithItsPlace() {
        var blocked = agent(AgentReport(.blocked, kind: .auth, app: "ssh"), tab: 2, title: "Main", pane: "%3", since: 10)
        blocked.window = main2
        let json = Agents.json([agent(AgentReport(.idle, app: "zsh"), since: 50), blocked], now: 72.6)
        let agents = json["agents"]?.array ?? []
        #expect(agents.count == 2)
        #expect(agents[0]["tab"] == .int(2))
        #expect(agents[0]["tab_title"] == .string("Main"))
        #expect(agents[0]["pane"] == .string("%3"))
        #expect(agents[0]["window"] == .string("Main: 2 claude"))
        #expect(agents[0]["place"] == .string("Main: 2 claude"))
        #expect(agents[0]["state"] == .string("blocked"))
        #expect(agents[0]["kind"] == .string("auth"))
        #expect(agents[0]["app"] == .string("ssh"))
        #expect(agents[0]["message"] == .null)
        #expect(agents[0]["seconds"] == .int(62))
        #expect(agents[0]["seen"] == .bool(false))
        #expect(agents[0]["host"] == .null)
        #expect(agents[1]["state"] == .string("idle"))
        #expect(agents[1]["pane"] == .null)
        #expect(agents[1]["window"] == .null)
        #expect(Agents.json([], now: 0) == ["agents": []])
    }

    @Test func aNotificationKeepsItsPlace() {
        let place = Agents.Place(tab: 4, pane: "%2")
        #expect(Agents.Place(userInfo: place.userInfo) == place)
        #expect(Agents.Place(userInfo: Agents.Place(tab: 1).userInfo) == Agents.Place(tab: 1))
        #expect(Agents.Place(userInfo: [:]) == nil)
        #expect(Agents.Place(userInfo: ["elabrava.agent.tab": "4"]) == nil)
    }

    // MARK: tmux and the socket

    @Test func tmuxsPanesAreRead() {
        let lines = [
            "%1\u{1F}Main\u{1F}2\u{1F}claude", "%2\u{1F}کار\u{1F}1\u{1F}vim", "3\u{1F}a\u{1F}1\u{1F}b", "%4\u{1F}a\u{1F}x\u{1F}b",
            "%5",
        ].map { $0 + String(repeating: "\u{1F}", count: 7) }
        let panes = TmuxPaneSearch.panes(lines)
        #expect(panes.map(\.pane) == ["%1", "%2"])
        #expect(panes.first?.window == main2)
    }

    @Test func agentsIsAMethodWithNoTab() throws {
        guard case .success(let request) = Control.parse(#"{"id":1,"method":"agents"}"#) else {
            Issue.record("agents is refused")
            return
        }
        #expect(request.call == .agents)
        #expect(request.call.tab == nil)
        #expect(Control.methods.contains("agents"))
        let line = try ControlCommand.request(["agents"], environment: ["ELABRAVA_TAB": "3", "TMUX_PANE": "%1"]).get()
        #expect(JSON(line: line)?["params"] == [:])
        #expect(MCPServer.tools.contains { $0.name == "elabrava_agents" && $0.method == "agents" })
    }

    @Test func theMenuBarKeyIsOffByDefault() {
        #expect(!Settings.defaults.agentStatus.menuBar)
        #expect(Settings(config: ConfigFile(text: "[agent_status]\nmenu_bar = true\n")).agentStatus.menuBar)
        let refused = Settings(config: ConfigFile(text: "[agent_status]\nmenu_bar = 1\n"))
        #expect(!refused.agentStatus.menuBar)
        #expect(refused.refused == ["agent_status.menu_bar"])
    }
}
