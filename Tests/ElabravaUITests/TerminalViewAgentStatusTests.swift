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

    /// A view whose permission notices and ended asks are recorded; the
    /// notices go unless `shows` is false (desktop notices off).
    @MainActor private final class AskRecorder {
        var notices: [(title: String, body: String, pane: String?, ask: String?, offersAlways: Bool)] = []
        var ended: [String] = []
        var answers: [PermissionAsks.Decision] = []
        var shows = true

        func watch(_ view: TerminalView) {
            view.onAgentNotification = { [unowned self] title, body, pane, ask, offersAlways, _ in
                notices.append((title, body, pane, ask, offersAlways))
                return shows
            }
            view.onAskEnded = { [unowned self] in ended.append($0) }
        }

        func ask(_ view: TerminalView, pane: String? = nil, always: String? = nil, timeout: Int = 25000) {
            view.ask(
                "state=blocked:kind=permission:app=claude-code", pane: pane, id: "", always: always, timeout: timeout
            ) { [unowned self] in answers.append($0) }
        }
    }

    @Test func anAskBehindGetsItsNoticeAndOneClickAnswers() throws {
        let (view, _, _) = view()
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.ask(view, pane: "%2")
        // A view with no window is not in front: the notice goes with the ask.
        #expect(recorder.notices.count == 1)
        let ask = try #require(recorder.notices.first?.ask)
        #expect(recorder.notices.first?.pane == "%2")
        #expect(recorder.notices.first?.title == "\u{2068}claude-code\u{2069} asks for permission")
        #expect(recorder.notices.first?.offersAlways == false)
        #expect(recorder.notices.first?.body.contains("Always Allow") == false)
        #expect(recorder.answers.isEmpty)
        // Nothing a program writes answers it, the same report again included.
        view.terminal.write(osc("state=blocked:kind=permission:app=claude-code"))
        view.terminal.write("\u{1b}]7502;pane=%2\u{07}" + osc("state=blocked:kind=permission:app=claude-code"))
        #expect(recorder.answers.isEmpty)
        #expect(view.decide(ask, .allow))
        #expect(!view.decide(ask, .deny))
        #expect(recorder.answers == [.allow])
        #expect(view.status.askTimers.isEmpty)
        // A report on the screen gives a notice with no ask.
        let (other, _, _) = self.view()
        let screen = AskRecorder()
        screen.watch(other)
        other.terminal.write(osc("state=blocked:kind=permission:app=claude-code"))
        #expect(screen.notices.count == 1)
        #expect(screen.notices.first?.ask == nil)
    }

    @Test func anAskWithARuleOffersAlwaysAllow() throws {
        let (view, _, _) = view()
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.ask(view, pane: "%2", always: "Bash(npm test:*)")
        let notice = try #require(recorder.notices.first)
        let ask = try #require(notice.ask)
        #expect(notice.offersAlways)
        #expect(notice.body.hasSuffix("\nAlways Allow keeps the rule \u{2068}Bash(npm test:*)\u{2069}."))
        #expect(view.decide(ask, .always))
        #expect(!view.decide(ask, .allow))
        #expect(recorder.answers == [.always])
        // An ask without a rule (in another tab, past the 3-second limit):
        // an `always` is no answer.
        let (other, _, _) = self.view()
        let plain = AskRecorder()
        plain.watch(other)
        plain.ask(other, pane: "%3")
        let token = try #require(plain.notices.first?.ask)
        #expect(plain.notices.first?.offersAlways == false)
        #expect(other.decide(token, .always))
        #expect(plain.answers == [.none])
    }

    @Test func noNoticeMeansNoWait() {
        let (view, _, _) = view()
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.shows = false
        recorder.ask(view)
        #expect(recorder.answers == [.none])
        var quiet = Settings.standard
        quiet.agentStatus.notify = false
        view.apply(quiet)
        recorder.shows = true
        view.terminal.write(osc("state=working"))
        recorder.ask(view)
        #expect(recorder.answers == [.none, .none])
        #expect(recorder.notices.count == 1)
        #expect(view.status.asks.tokens.isEmpty)
    }

    @Test func theAgentGoingOnEndsTheAskAndItsNotice() throws {
        let (view, _, _) = view()
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.ask(view)
        let ask = try #require(recorder.notices.first?.ask)
        view.receiveStatus("state=working:app=claude-code", pane: nil)
        #expect(recorder.answers == [.none])
        #expect(recorder.ended == [ask])
        #expect(!view.decide(ask, .allow))
        // The tab closing ends an ask too.
        recorder.ask(view)
        view.endAsks()
        #expect(recorder.answers == [.none, .none])
        #expect(recorder.ended.count == 2)
    }

    @Test func theTimeEndsTheAsk() async throws {
        let (view, _, _) = view()
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.ask(view, timeout: 10)
        let ask = try #require(recorder.notices.first?.ask)
        for _ in 0..<100 where recorder.answers.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(recorder.answers == [.none])
        #expect(recorder.ended == [ask])
        #expect(view.status.askTimers.isEmpty)
    }

    @Test func aRecordThatStaysBlockedRemindsOnceByOneTimer() throws {
        let (view, _, notices) = view()
        var settings = Settings.standard
        settings.agentStatus.remindAfter = 60
        view.apply(settings)
        #expect(view.status.reminder == nil)
        view.terminal.write(osc("state=blocked:kind=permission:app=claude-code"))
        #expect(notices() == ["\u{2068}claude-code\u{2069} asks for permission"])
        let due = try #require(view.status.reminderDue)
        #expect(view.status.reminder != nil)
        view.remindNow(at: due)
        #expect(notices().last == "Still waiting: \u{2068}claude-code\u{2069} asks for permission")
        #expect(notices().count == 2)
        #expect(view.status.reminder == nil)
        #expect(view.status.reminderDue == nil)
        // Off: no timer.
        let (off, _, _) = self.view()
        off.terminal.write(osc("state=blocked:app=claude-code"))
        #expect(off.status.reminder == nil)
    }

    @Test func anOpenAskHoldsTheReminder() throws {
        let (view, _, _) = view()
        var settings = Settings.standard
        settings.agentStatus.remindAfter = 60
        view.apply(settings)
        let recorder = AskRecorder()
        recorder.watch(view)
        recorder.ask(view, pane: "%2")
        let ask = try #require(recorder.notices.first?.ask)
        #expect(view.status.reminderDue == nil)
        let later = ProcessInfo.processInfo.systemUptime + 61
        view.remindNow(at: later)
        #expect(recorder.notices.count == 1)
        // The ask's time ends it: its notice goes, and the reminder comes without buttons.
        view.askTimedOut(ask)
        #expect(recorder.ended == [ask])
        #expect(view.status.reminderDue != nil)
        view.remindNow(at: later)
        #expect(recorder.notices.count == 2)
        #expect(recorder.notices.last?.title == "Still waiting: \u{2068}claude-code\u{2069} asks for permission")
        #expect(recorder.notices.last?.pane == "%2")
        #expect(recorder.notices.last?.ask == nil)
    }

    /// Deny on a plain ask; Always Allow on an ask that names its rule.
    @Test(arguments: [
        (#""app":"claude-code""#, PermissionAsks.Decision.deny, false),
        (#""app":"claude-code","always":"Bash(npm test:*)""#, .always, true),
    ])
    func theSocketsAskAnswersWithTheClick(params: String, click: PermissionAsks.Decision, offersAlways: Bool) throws {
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
        let (tab, window, view) = try #require(terminals.open())
        defer { window.close() }
        let recorder = AskRecorder()
        recorder.watch(view)
        // The pane of an agent in tmux: the tab's own record would follow
        // the tab's shell, which has no program in front here.
        terminals.tabOfPane = { _, then in then(tab) }
        var replies: [String] = []
        let request = try Control.parse(#"{"id":7,"method":"ask","params":{"pane":"%4",\#(params)}}"#).get()
        terminals.handle(request) { replies.append($0.line) }
        #expect(replies.isEmpty)
        #expect(recorder.notices.first?.pane == "%4")
        #expect(recorder.notices.first?.offersAlways == offersAlways)
        let ask = try #require(recorder.notices.first?.ask)
        #expect(terminals.view(ofTab: tab)?.decide(ask, click) == true)
        #expect(replies.count == 1)
        #expect(replies.first?.contains(#""decision":"\#(click.rawValue)""#) == true)
        #expect(replies.first?.contains(#""id":7"#) == true)
    }
}
