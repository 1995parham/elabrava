import AppKit
import ElabravaCore

/// A tab's progress and bell (`ProgressWatch`, `BellWatch`), and what shows
/// them: the strip under the title bar, the timer that clears a report no
/// program repeats, and the wait for the tab to be shown after a bell.
struct TabStatus {
    var progress = ProgressWatch()
    var bell = BellWatch()
    /// The program status records (OSC 7501; `TerminalView+AgentStatus`).
    var agent = AgentStatusWatch()
    /// Waits for the window to become key, to take the done and error records away.
    var agentShownObserver: NSObjectProtocol?
    /// Gives the notice the interval held back at its end.
    var heldNotice: DispatchWorkItem?
    /// The group of the program that reported working or blocked
    /// (`checkForeground`).
    var foreground: ForegroundWatch?
    /// The tmux pane of the `status` report being written (`receiveStatus`).
    var reportingPane: String?
    /// Clears the report at its deadline.
    var expiry: DispatchWorkItem?
    var strip: ProgressStrip?
    /// Waits for the window to become key, to take the bell's mark away.
    var shownObserver: NSObjectProtocol?
    /// The progress or the bell's mark changed, for the Dock and `ctl list`.
    var onChange: (() -> Void)?
}

/// A program's progress (OSC 9;4): a strip under the title bar, a prefix in
/// the tab's title, and the Dock icon (`DockProgress`). A remove, the end of
/// the shell's command (OSC 133 D) and 15 seconds with no report clear it.
extension TerminalView {
    /// From `init`: the terminal's progress reports.
    func connectProgress() {
        terminal.onProgress = { [weak self] report in self?.progressReported(report) }
    }

    private func progressReported(_ report: ProgressReport) {
        let now = ProcessInfo.processInfo.systemUptime
        let changed = status.progress.receive(report, at: now)
        scheduleExpiry(now: now)
        if changed { progressChanged() }
    }

    /// The shell's command ended: its progress goes with it.
    func progressEnded() {
        guard status.progress.commandEnded() else { return }
        scheduleExpiry(now: ProcessInfo.processInfo.systemUptime)
        progressChanged()
    }

    /// Clears the report when its deadline is past; the timer calls it.
    func expireProgress(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if status.progress.expire(at: now) { progressChanged() }
    }

    private func scheduleExpiry(now: TimeInterval) {
        status.expiry?.cancel()
        status.expiry = nil
        guard let deadline = status.progress.deadline else { return }
        let expiry = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.expireProgress() } }
        status.expiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + max(deadline - now, 0), execute: expiry)
    }

    private func progressChanged() {
        let report = status.progress.report
        if report != nil, status.strip == nil {
            let strip = ProgressStrip()
            addSubview(strip)
            status.strip = strip
        }
        status.strip?.report = report
        placeProgress()
        showTitle()
        status.onChange?()
    }

    /// The strip's place: the top edge, below the title bar and the tab bar.
    func placeProgress() {
        status.strip?.frame = NSRect(x: 0, y: titlebarHeight, width: bounds.width, height: ProgressStrip.height)
    }

    /// The tab's title: the program's, after the bell's mark, the progress
    /// and the program status, and the lock while the tab wants secure input.
    /// An ssh tab's is the host until the program sets one, with the
    /// connection's mark first while it waits (`TerminalView+Reconnect`).
    func showTitle() {
        let program = terminal.title.isEmpty ? reconnect.watch?.host ?? "" : terminal.title
        let title = Tabs.title(
            program, progress: status.progress.report, bell: status.bell.marked, agent: status.agent.current,
            connection: connectionMark)
        onTitle?(SecureInput.title(title, secure: wantsSecureInput))
    }
}
