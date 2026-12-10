import ElabravaCore
import Foundation
import Testing

/// A tab's icon: its look as ⌘T's list gives the line, in the tab's colour,
/// and the program status and the progress over it.
@Suite struct TabIconTests {
    private let theme = Theme.night
    private let red = RGB(hex: "#e5484d")!

    private func rules(_ texts: [String]) throws -> [TmuxPicker.Rule] { try TmuxPicker.rules(texts).get() }
    private func palette(_ index: Int) -> RGB { TabColors.Color.palette(index).resolved(in: theme) }

    @Test func eachKindHasItsOwnLook() {
        let host = TabIcon.look(of: .host("prod-1"), rules: [], color: nil, theme: theme)
        #expect(host == TabIcon(.icon(.symbol("network")), tint: palette(4)))
        let session = TabIcon.look(of: .session("Main"), rules: [], color: nil, theme: theme)
        #expect(session == TabIcon(.icon(.symbol("terminal.fill")), tint: palette(2)))
        let shell = TabIcon.look(of: .shell, rules: [], color: nil, theme: theme)
        #expect(shell == TabIcon(.icon(.symbol("apple.terminal")), tint: palette(6)))
    }

    @Test func thePickersRulesChooseTheIconAndTheTint() throws {
        let rules = try rules(["host:prod-* server.rack red", "layout:main house.fill", "session:hatchup* 🐣", "shell:* 🐚"])
        let host = TabIcon.look(of: .host("prod-1"), rules: rules, color: nil, theme: theme)
        #expect(host == TabIcon(.icon(.symbol("server.rack")), tint: palette(1)))
        // A layout's rule matches its session.
        let layout = TabIcon.look(of: .session("main"), rules: rules, color: nil, theme: theme)
        #expect(layout == TabIcon(.icon(.symbol("house.fill")), tint: palette(2)))
        let session = TabIcon.look(of: .session("hatchup-api"), rules: rules, color: nil, theme: theme)
        #expect(session.picture == .icon(.text("🐣")))
        #expect(TabIcon.look(of: .shell, rules: rules, color: nil, theme: theme).picture == .icon(.text("🐚")))
    }

    @Test func theTabsColourGoesOverTheKindsButNotOverARulesColour() throws {
        let rules = try rules(["host:prod-* server.rack blue", "session:Main house.fill"])
        #expect(TabIcon.look(of: .session("Main"), rules: rules, color: red, theme: theme).tint == red)
        #expect(TabIcon.look(of: .shell, rules: [], color: red, theme: theme).tint == red)
        #expect(TabIcon.look(of: .host("prod-1"), rules: rules, color: red, theme: theme).tint == palette(4))
    }

    @Test func aWaitingOrFailedProgramGoesOverEverything() {
        let look = TabIcon.look(of: .shell, rules: [], color: nil, theme: theme)
        let progress = ProgressReport(.set, percent: 40)
        func icon(_ agent: AgentReport) -> TabIcon { TabIcon.icon(look, agent: agent, progress: progress, theme: theme) }
        #expect(icon(AgentReport(.blocked)) == TabIcon(.icon(.symbol("hand.raised.fill")), tint: palette(1), motion: .bounce))
        #expect(icon(AgentReport(.blocked, kind: .permission)).picture == .icon(.symbol("hand.raised.fill")))
        #expect(icon(AgentReport(.blocked, kind: .question)).picture == .icon(.symbol("questionmark.circle.fill")))
        #expect(icon(AgentReport(.blocked, kind: .auth)).picture == .icon(.symbol("key.fill")))
        #expect(
            icon(AgentReport(.error))
                == TabIcon(.icon(.symbol("exclamationmark.triangle.fill")), tint: palette(1), motion: .bounce))
    }

    @Test func theProgressIsARing() {
        let look = TabIcon.look(of: .shell, rules: [], color: red, theme: theme)
        func icon(_ progress: ProgressReport, agent: AgentReport? = nil) -> TabIcon {
            TabIcon.icon(look, agent: agent, progress: progress, theme: theme)
        }
        #expect(icon(ProgressReport(.set, percent: 42)) == TabIcon(.ring(0.42), tint: red))
        #expect(icon(ProgressReport(.pause, percent: 10)) == TabIcon(.ring(0.1), tint: palette(3)))
        #expect(icon(ProgressReport(.error)) == TabIcon(.ring(1), tint: palette(1)))
        #expect(icon(ProgressReport(.indeterminate)) == TabIcon(look.picture, tint: red, motion: .pulse))
        #expect(icon(ProgressReport(.remove)) == look)
        // The progress goes over a program that is done or at work.
        #expect(icon(ProgressReport(.set, percent: 42), agent: AgentReport(.done)).picture == .ring(0.42))
        #expect(icon(ProgressReport(.set, percent: 42), agent: AgentReport(.working)).picture == .ring(0.42))
    }

    @Test func aProgramAtWorkPulsesTheLookAndADoneOneBounces() {
        let look = TabIcon.look(of: .session("Main"), rules: [], color: nil, theme: theme)
        let working = TabIcon.icon(look, agent: AgentReport(.working), progress: nil, theme: theme)
        #expect(working == TabIcon(look.picture, tint: look.tint, motion: .pulse))
        let done = TabIcon.icon(look, agent: AgentReport(.done), progress: nil, theme: theme)
        #expect(done == TabIcon(.icon(.symbol("checkmark.circle.fill")), tint: palette(2), motion: .bounce))
        #expect(TabIcon.icon(look, agent: AgentReport(.idle), progress: nil, theme: theme) == look)
        #expect(TabIcon.icon(look, agent: nil, progress: nil, theme: theme) == look)
    }

    @Test func aTitleBesideTheIconKeepsOnlyTheConnectionAndTheBell() {
        #expect(Tabs.titleBesideIcon("make", bell: true, connection: "⏳") == "⏳ 🔔 make")
        #expect(Tabs.titleBesideIcon("make", bell: false, connection: nil) == "make")
    }

    @Test func aLostConnectionGoesOverEverything() {
        let icon = TabIcon.icon(
            TabIcon.look(of: .host("prod-1"), rules: [], color: nil, theme: theme), agent: AgentReport(.working),
            progress: nil, theme: theme)
        let lost = TabIcon.marked(icon, TabIcon.Marks(connection: .lost), theme: theme)
        #expect(lost == TabIcon(.icon(.symbol(TabIcon.lostSymbol)), tint: palette(1), motion: .bounce))
        let retrying = TabIcon.marked(icon, TabIcon.Marks(connection: .retrying(at: 5)), theme: theme)
        #expect(retrying == TabIcon(.icon(.symbol(TabIcon.retryingSymbol)), tint: palette(3), motion: .rotate))
        #expect(TabIcon.marked(icon, TabIcon.Marks(connection: .connected(since: 0)), theme: theme) == icon)
    }

    @Test func theBadgeCountsWaitingAgentsThenMarksAFailureThenNewOutput() {
        let look = TabIcon.look(of: .shell, rules: [], color: nil, theme: theme)
        func badge(_ marks: TabIcon.Marks) -> TabIcon.Badge? { TabIcon.marked(look, marks, theme: theme).badge }
        #expect(badge(TabIcon.Marks()) == nil)
        // One waiting agent is the icon itself: no count.
        #expect(badge(TabIcon.Marks(waiting: [AgentReport(.done)])) == nil)
        #expect(badge(TabIcon.Marks(waiting: [AgentReport(.done), AgentReport(.done)])) == .count(2, palette(2)))
        let urgent = TabIcon.Marks(waiting: [AgentReport(.done), AgentReport(.blocked), AgentReport(.done)], failed: 1)
        #expect(badge(urgent) == .count(3, palette(1)))
        #expect(badge(TabIcon.Marks(failed: 2, newOutput: true)) == .dot(palette(1)))
        #expect(badge(TabIcon.Marks(newOutput: true)) == .dot(theme.foreground))
    }

    @Test func waitingCountsTheRecordsNotSeenThatWait() {
        var watch = AgentStatusWatch()
        let states: [(String, AgentReport.State)] = [("%1", .done), ("%2", .blocked), ("%3", .working), ("%4", .idle)]
        for (pane, state) in states { _ = watch.receive(AgentReport(state), pane: pane, at: 1, inFront: false, notify: false) }
        #expect(TabIcon.Marks.waiting(in: watch).map(\.state).sorted { $0.rawValue < $1.rawValue } == [.blocked, .done])
    }

    @Test func theTooltipSaysWhatTheIconShows() throws {
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        let agent = (report: AgentReport(.blocked, kind: .permission, app: "claude-code", message: "Run npm test?"), since: since)
        let text = try #require(
            TabIcon.tooltip(
                subject: .session("Main"), agent: agent, progress: ProgressReport(.set, percent: 40),
                marks: TabIcon.Marks(connection: .lost, waiting: [agent.report, AgentReport(.done)], failed: 2, newOutput: true)))
        let time = since.formatted(date: .omitted, time: .shortened)
        #expect(
            text.split(separator: "\n").map(String.init) == [
                "Connection lost: press Return to connect again", "claude-code: asks for permission since \(time)",
                "Run npm test?", "2 agents wait for you", "Progress 40%", "The last command failed (exit 2)", "New output",
                "tmux session: Main",
            ])
        #expect(TabIcon.tooltip(subject: .shell, agent: nil, progress: nil, marks: TabIcon.Marks()) == nil)
        #expect(TabIcon.tooltip(subject: .host("prod-1"), agent: nil, progress: nil, marks: TabIcon.Marks()) == "Host: prod-1")
    }

    @Test func aStatusBarAloneIsNoNewOutput() {
        #expect(!TabIcon.isNewOutput(.none, rows: 24))
        #expect(TabIcon.isNewOutput(.all, rows: 24))
        #expect(!TabIcon.isNewOutput(.rows([0]), rows: 24))
        #expect(!TabIcon.isNewOutput(.rows([23]), rows: 24))
        #expect(!TabIcon.isNewOutput(.rows([0, 23]), rows: 24))
        #expect(TabIcon.isNewOutput(.rows([5, 23]), rows: 24))
    }
}
