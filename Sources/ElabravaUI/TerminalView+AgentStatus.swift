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
        // A tab whose shell `exec`ed tmux (`[tmux] tabs`) has tmux's client
        // as its shell, and the client ends only with the tab: its group
        // never holds anything but the "shell", and the watch would take
        // each report away at once. The pane's program reports again.
        if let pty, report.state == .working || report.state == .blocked, !TmuxPaneModes.isTmux(pty.pid) {
            var watch = status.foreground ?? ForegroundWatch(shell: pty.pid)
            watch.reported(foreground: pty.foregroundGroup)
            status.foreground = watch
        }
        let change = status.agent.receive(
            report, at: ProcessInfo.processInfo.systemUptime, inFront: agentInFront,
            notify: settings.agentStatus.notify)
        if let notice = change.notice { show(notice) }
        if change.changed { agentStatusChanged() }
        scheduleHeldNotice()
    }

    /// Whether the person sees this tab now, as the bell decides.
    private var agentInFront: Bool {
        window.map {
            BellWatch.inFront(
                appActive: NSApp.isActive, windowKey: $0.isKeyWindow, miniaturized: $0.isMiniaturized,
                takesKeysWithoutActivating: $0.styleMask.contains(.nonactivatingPanel))
        } ?? false
    }

    private func show(_ notice: AgentStatusWatch.Notice) {
        let text = notice.text(tab: Tabs.title(terminal.title))
        Self.agentLog.info("a program is \(notice.report.state.rawValue, privacy: .public) behind")
        onNotification?(text.title, text.body)
    }

    /// A notice the interval held back comes at its end (`heldUntil`).
    private func scheduleHeldNotice() {
        guard let due = status.agent.heldUntil, status.heldNotice == nil else { return }
        let release = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.releaseHeldNotice() } }
        status.heldNotice = release
        let wait = max(due - ProcessInfo.processInfo.systemUptime, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: release)
    }

    /// The timer: the held notice, for the tab's status now; a later notice
    /// may have moved the end, so it waits again then.
    func releaseHeldNotice(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        status.heldNotice = nil
        if let notice = status.agent.releaseHeld(at: now, inFront: agentInFront, notify: settings.agentStatus.notify) {
            show(notice)
        }
        scheduleHeldNotice()
    }

    /// A new shell prompt: the program that reported has ended.
    func agentPromptStarted() {
        if status.agent.promptStarted() { agentStatusChanged() }
    }

    /// After output, `ctl list` and the password prompt's read: when the
    /// program that reported working or blocked has ended
    /// (`ForegroundWatch`), its records go, also without shell integration.
    func checkForeground() {
        guard var watch = status.foreground, let group = watch.reporter else { return }
        let ended = watch.update(members: ProcessGroup.members(group))
        status.foreground = watch
        if ended, status.agent.programEnded() { agentStatusChanged() }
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

    /// Done and error records wait for the window to become key.
    func waitForAgentShown() {
        guard status.agent.waitsToBeShown, status.agentShownObserver == nil, let window else { return }
        status.agentShownObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.agentStatusShown() } }
    }

    private func agentStatusChanged() {
        showTitle()
        waitForAgentShown()
        status.onChange?()
        // For `ctl wait status=`: showing the tab or a reload changes the
        // status with no output.
        onChange?()
    }
}
