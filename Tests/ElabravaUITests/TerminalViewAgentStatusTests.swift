import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A program's status (OSC 7501) in the view: the title's mark, the
/// notification, the prompt and the settings, with the reports written to
/// the terminal: no window, no shell.
@MainActor @Suite struct TerminalViewAgentStatusTests {
    init() { TerminalFonts.register() }

    private func osc(_ body: String) -> String { "\u{1b}]7501;\(body)\u{07}" }

    /// A view, the titles it gives and the notifications it asks for.
    private func view() -> (TerminalView, () -> [String], () -> [String]) {
        _ = NSApplication.shared
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        var titles: [String] = []
        var notices: [String] = []
        view.onTitle = { titles.append($0) }
        view.onNotification = { title, _ in notices.append(title) }
        return (view, { titles }, { notices })
    }

    @Test func aBlockedProgramMarksTheTitleAndNotifiesBehind() {
        let (view, titles, notices) = view()
        var changes = 0
        view.status.onChange = { changes += 1 }
        view.terminal.write("\u{1b}]2;agent\u{07}" + osc("state=working:app=claude-code"))
        #expect(titles().last == "● agent")
        #expect(notices().isEmpty)
        // A view with no window is not in front, so blocked notifies.
        view.terminal.write(osc("state=blocked:kind=permission:app=claude-code"))
        #expect(titles().last == "✋ agent")
        #expect(notices() == ["\u{2068}claude-code\u{2069} asks for permission"])
        #expect(changes == 2)
        // The shell's next prompt ends it.
        view.terminal.write("\u{1b}]133;A\u{07}")
        #expect(view.status.agent.current == nil)
        #expect(titles().last == "agent")
    }

    @Test func aNoticeTheIntervalHeldComesAtItsEnd() {
        let (view, _, notices) = view()
        view.terminal.write(osc("state=blocked:kind=permission:app=agent") + osc("state=done:app=agent"))
        #expect(notices() == ["\u{2068}agent\u{2069} asks for permission"])
        #expect(view.status.heldNotice != nil)
        view.releaseHeldNotice(at: ProcessInfo.processInfo.systemUptime + AgentStatusWatch.notifyInterval)
        #expect(notices().last == "\u{2068}agent\u{2069} is done")
        #expect(view.status.heldNotice == nil)
    }

    @Test func doneStaysUntilTheTabIsShown() {
        let (view, titles, _) = view()
        view.terminal.write("\u{1b}]2;agent\u{07}" + osc("state=done") + "\u{1b}]133;A\u{07}")
        #expect(titles().last == "✓ agent")
        // Showing the tab prints nothing, but `ctl wait status=` looks again.
        var changes = 0
        view.onChange = { changes += 1 }
        view.agentStatusShown()
        #expect(titles().last == "agent")
        #expect(changes == 1)
    }

    @Test func anOSC7502NamesThePaneOfTheNextReport() {
        let (view, titles, _) = view()
        let pane = "\u{1b}]7502;pane=%3\u{07}"
        view.terminal.write("\u{1b}]2;agent\u{07}" + pane + osc("state=done:app=claude-code"))
        #expect(view.status.agent.entries.map(\.pane) == ["%3"])
        #expect(titles().last == "✓ agent")
        // The next report without one is the tab's own.
        view.terminal.write(osc("state=working:app=make"))
        #expect(view.status.agent.entries.map(\.pane) == [nil, "%3"])
        // A pane's done record stays, seen, when the tab is shown.
        view.agentStatusShown()
        #expect(view.status.agent.entries.map(\.pane) == [nil, "%3"])
        #expect(view.status.agent.entries.map(\.seen) == [false, true])
        // A pane named over a second ago is forgotten.
        view.status.nextPane.name("%9", at: ProcessInfo.processInfo.systemUptime - 2)
        view.terminal.write(osc("state=blocked:app=late"))
        #expect(view.status.agent.entries.compactMap(\.pane) == ["%3"])
    }

    @Test func theSettingsTurnItOffAndQuiet() {
        let (view, _, notices) = view()
        var quiet = Settings.standard
        quiet.agentStatus.notify = false
        view.apply(quiet)
        view.terminal.write(osc("state=blocked"))
        #expect(view.status.agent.current?.state == .blocked)
        #expect(notices().isEmpty)
        var off = quiet
        off.agentStatus.enabled = false
        var changes = 0
        view.onChange = { changes += 1 }
        view.apply(off)
        #expect(view.status.agent.current == nil)
        #expect(changes == 1)
        view.terminal.write(osc("state=working"))
        #expect(view.status.agent.current == nil)
    }

    @Test func aClosedTabLeavesTheDocksBadge() async throws {
        _ = NSApplication.shared
        let terminals = Terminals()
        terminals.makeWindow = { _, _, _ in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled, .closable],
                backing: .buffered, defer: true)
            window.setTerminal(view, settings: .standard)
            return (window, view)
        }
        let agents = AgentsController(terminals: terminals)
        ElabravaApp.watchBlocked(in: terminals, agents: agents)
        let (_, window, view) = try #require(terminals.open())
        view.terminal.write(osc("state=blocked:kind=permission"))
        ElabravaApp.showBlocked(in: terminals)
        #expect(NSApp.dockTile.badgeLabel == "1")
        window.close()
        // The count runs a turn of the main queue after the close.
        for _ in 0..<50 where NSApp.dockTile.badgeLabel != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(NSApp.dockTile.badgeLabel == nil)
    }
}
