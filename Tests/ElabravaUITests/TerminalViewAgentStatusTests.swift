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
}
