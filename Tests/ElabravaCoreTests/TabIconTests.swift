import ElabravaCore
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
}
