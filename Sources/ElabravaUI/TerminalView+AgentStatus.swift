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
        terminal.onPaneReport = { [weak self] pane in
            self?.status.nextPane.name(pane, at: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func agentReported(_ report: AgentReport) {
        let now = ProcessInfo.processInfo.systemUptime
        // The pane of a `status` report, else the one an OSC 7502 just named
        // (a program in a tmux pane, here or on an ssh host).
        let pane = status.reportingPane ?? status.nextPane.take(at: now)
        // A tab whose shell `exec`ed tmux (`[tmux] tabs`) has tmux's client
        // as its shell, and the client ends only with the tab: its group
        // never holds anything but the "shell", and the watch would take
        // each report away at once. The pane's program reports again. A
        // report for a tmux pane (`status` with `pane`, OSC 7502) is not of
        // this tab's group either.
        if let pty, report.state == .working || report.state == .blocked, pane == nil,
            !TmuxPaneModes.isTmux(pty.pid)
        {
            var watch = status.foreground ?? ForegroundWatch(shell: pty.pid)
            watch.reported(foreground: pty.foregroundGroup)
            status.foreground = watch
        }
        let change = status.agent.receive(
            report, pane: pane, at: now, inFront: agentInFront,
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
        if let onAgentNotification {
            onAgentNotification(text.title, text.body, notice.pane)
        } else {
            onNotification?(text.title, text.body)
        }
    }

    /// The control socket's `status`: the report goes in as the program
    /// would have written it, so the library checks it, and the record
    /// keeps the tmux `pane` it names (nil for the tab's own).
    func receiveStatus(_ report: String, pane: String?) {
        status.reportingPane = pane
        defer { status.reportingPane = nil }
        output(Data("\u{1B}]7501;\(report)\u{1B}\\".utf8))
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

    /// tmux listed its panes: the records of a pane that is gone go.
    func keepAgentPanes(_ panes: Set<String>) {
        if status.agent.keepPanes(panes) { agentStatusChanged() }
    }

    /// tmux's agent options of the panes of the sessions this tab shows
    /// (`AgentStatusWatch.adopt`); nothing while `[agent_status]` is off.
    func adoptAgentPanes(_ options: [String: (record: TmuxAgentOptions.Record, since: TimeInterval)]) {
        if settings.agentStatus.enabled, status.agent.adopt(options) { agentStatusChanged() }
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
