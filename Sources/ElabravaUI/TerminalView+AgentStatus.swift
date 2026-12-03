import AppKit
import ElabravaCore
import os

/// A program's status (OSC 7501), such as a coding agent that works, waits
/// for permission or is done: a mark in the tab's title, `ctl list`, and a
/// notification when it becomes blocked or done in a tab that is not in
/// front (`[agent_status]`). `AgentStatusWatch` keeps the records.
extension TerminalView {
    private static let agentLog = Logger(subsystem: "me.parham1995.elabrava", category: "agent_status")

    /// From `init`: the terminal's status reports.
    func connectAgentStatus() {
        terminal.onAgentStatus = { [weak self] report in self?.agentReported(report) }
    }

    private func agentReported(_ report: AgentReport) {
        let inFront =
            window.map {
                BellWatch.inFront(
                    appActive: NSApp.isActive, windowKey: $0.isKeyWindow, miniaturized: $0.isMiniaturized,
                    takesKeysWithoutActivating: $0.styleMask.contains(.nonactivatingPanel))
            } ?? false
        let change = status.agent.receive(
            report, at: ProcessInfo.processInfo.systemUptime, inFront: inFront, notify: settings.agentStatus.notify)
        if let notice = change.notice {
            let text = notice.text(tab: Tabs.title(terminal.title))
            Self.agentLog.info("a program is \(report.state.rawValue, privacy: .public) behind")
            onNotification?(text.title, text.body)
        }
        if change.changed { agentStatusChanged() }
    }

    /// A new shell prompt: the program that reported has ended.
    func agentPromptStarted() {
        if status.agent.promptStarted() { agentStatusChanged() }
    }

    /// The tab is in front again: its done and error records go.
    func agentStatusShown() {
        if let observer = status.agentShownObserver { NotificationCenter.default.removeObserver(observer) }
        status.agentShownObserver = nil
        if status.agent.shown() { agentStatusChanged() }
    }

    /// `[agent_status]` changed: off drops the records and the reports.
    func applyAgentStatus(_ options: AgentStatusOptions) {
        terminal.apply(options)
        if !options.enabled, status.agent.clear() { agentStatusChanged() }
    }

    private func agentStatusChanged() {
        showTitle()
        if status.agent.waitsToBeShown, status.agentShownObserver == nil, let window {
            status.agentShownObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.agentStatusShown() } }
        }
        status.onChange?()
        // For `ctl wait status=`: showing the tab or a reload changes the
        // status with no output.
        onChange?()
    }
}
