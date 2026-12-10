import AppKit
import ElabravaCore
import os

/// A program's status (OSC 7501), such as a coding agent that works, waits
/// for permission or is done: a mark in the tab's title, `ctl list`, and a
/// notification when it becomes blocked or done in a tab that is not in
/// front, or in a tmux pane the tab's client does not show
/// (`[agent_status]`). `AgentStatusWatch` keeps the records.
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
            report, pane: pane, at: now, inFront: sees(pane, tab: agentInFront),
            notify: settings.agentStatus.notify)
        if let notice = change.notice { show(notice) }
        if change.changed { agentStatusChanged() }
        if let pane, status.agent.awaitedPanes.contains(pane) { lookAtPane(pane) }
        scheduleHeldNotice()
        settleAsks()
        scheduleReminder()
    }

    /// Whether the person sees the place of a record of `pane` (nil: the
    /// tab's own): the tab's rule, and for a pane the last fresh answer of
    /// the tab's tmux (`TmuxPaneSight.sees`); nil when the tab is in front
    /// and tmux must be asked first.
    private func sees(_ pane: String?, tab inFront: Bool) -> Bool? {
        guard inFront, pane != nil, let paneSights else { return inFront }
        guard let sight = paneSights.sight(server: tabColor.host) else { return nil }
        return TmuxPaneSight.sees(tab: true, pane: pane, sight: sight, session: tabColor.session)
    }

    /// Asks the tab's tmux whether its client shows `pane`, off the main
    /// thread; the notice the pane's report waits for comes with the
    /// answer, or with the tab's rule when tmux does not answer in time.
    private func lookAtPane(_ pane: String) {
        paneSights?.look(server: tabColor.host) { [weak self] sight in
            guard let self else { return }
            let seen = TmuxPaneSight.sees(tab: agentInFront, pane: pane, sight: sight, session: tabColor.session)
            if let notice = status.agent.sighted(
                pane: pane, seen: seen, at: ProcessInfo.processInfo.systemUptime, notify: settings.agentStatus.notify)
            {
                show(notice)
            }
            scheduleHeldNotice()
            settleAsks()
        }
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
            // A permission request's notice gets Allow and Deny, and Always
            // Allow with the rule it keeps when the ask offers one; its
            // reminder never does, as it waits while the ask does.
            let ask =
                !notice.reminder && notice.report.state == .blocked && notice.report.kind == .permission
                ? status.asks.token(pane: notice.pane, id: notice.report.id) : nil
            let always = ask.flatMap(status.asks.always)
            let body = always.map { PermissionAsks.body(text.body, always: $0) } ?? text.body
            if onAgentNotification(text.title, body, notice.pane, ask, always != nil, notice.report.state), let ask {
                status.asks.notified(ask)
            }
        } else {
            onNotification?(text.title, text.body)
        }
    }

    /// The control socket's `ask`: the report goes in as `status` writes
    /// it, and `reply` gets the person's click on Allow, Always Allow (with
    /// `always`, the rule it keeps) or Deny of its notice, or `none` when no
    /// notice went, the record changed, a newer ask came for it, the tab
    /// closed or `timeout` (milliseconds) passed.
    func ask(
        _ report: String, pane: String?, id: String, always: String? = nil, timeout: Int,
        reply: @escaping (PermissionAsks.Decision) -> Void
    ) {
        let token = UUID().uuidString
        let earlier = status.asks.open(token: token, pane: pane, id: id, always: always) { [weak self] decision in
            self?.status.askTimers.removeValue(forKey: token)?.cancel()
            reply(decision)
        }
        asksEnded(earlier)
        let expiry = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.askTimedOut(token) } }
        status.askTimers[token] = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeout), execute: expiry)
        receiveStatus(report, pane: pane)
        // A report that changes nothing (the same blocked report again)
        // does not settle the asks itself.
        settleAsks()
    }

    /// The time of the ask `token` is over: `none`, and its notice goes.
    func askTimedOut(_ token: String) {
        if status.asks.answer(token, .none) { asksEnded([token]) }
    }

    /// A click on the notice of the ask `token`: Allow, Always Allow, Deny, or `none` for
    /// the notice itself or its dismissal. False when the ask has answered.
    @discardableResult
    func decide(_ token: String, _ decision: PermissionAsks.Decision) -> Bool {
        status.asks.answer(token, decision)
    }

    /// The ask the tab's icon answers: the one of the record the icon
    /// shows, while it asks for permission; nil with none.
    var iconAsk: (token: String, report: AgentReport, always: String?)? {
        guard let current = status.agent.current, current.state == .blocked, current.kind == .permission,
            let token = status.asks.token(pane: status.agent.currentPane, id: current.id)
        else { return nil }
        return (token, current, status.asks.always(token))
    }

    /// A click on Allow, Always Allow or Deny in the tab icon's popover:
    /// the person's own click, as on the notice. The notice goes. False
    /// when the ask has answered.
    @discardableResult
    func decideFromIcon(_ token: String, _ decision: PermissionAsks.Decision) -> Bool {
        guard status.asks.answer(token, decision) else { return false }
        asksEnded([token])
        showTitle()
        return true
    }

    /// Ends with `none` the asks whose record is no longer blocked for
    /// permission, or whose notice did not go and will not come.
    private func settleAsks() {
        guard !status.asks.tokens.isEmpty else { return }
        let agent = status.agent
        asksEnded(
            status.asks.settle(
                record: { agent.record(pane: $0, id: $1) }, noticeWaits: { agent.noticeWaits(pane: $0, id: $1) }))
    }

    /// The tab closes: every ask answers `none`.
    func endAsks() { asksEnded(status.asks.endAll()) }

    private func asksEnded(_ tokens: [String]) {
        for token in tokens { onAskEnded?(token) }
        // An open ask held its record's reminder.
        if !tokens.isEmpty { scheduleReminder() }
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
    /// may have moved the end, so it waits again then. When the tab is in
    /// front and the status is a pane's, tmux says first whether its client
    /// shows the pane.
    func releaseHeldNotice(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        status.heldNotice = nil
        guard agentInFront, status.agent.currentPane != nil, let paneSights else {
            return releaseHeldNotice(at: now, sight: nil)
        }
        paneSights.look(server: tabColor.host) { [weak self] sight in self?.releaseHeldNotice(at: now, sight: sight) }
    }

    private func releaseHeldNotice(at now: TimeInterval, sight: TmuxPaneSight?) {
        let inFront = TmuxPaneSight.sees(
            tab: agentInFront, pane: status.agent.currentPane, sight: sight, session: tabColor.session)
        if let notice = status.agent.releaseHeld(at: now, inFront: inFront, notify: settings.agentStatus.notify) {
            show(notice)
        }
        scheduleHeldNotice()
        settleAsks()
    }

    /// `[agent_status] remind_after` in seconds; nil when it is 0 or
    /// `notify` is off.
    private var remindAfter: TimeInterval? {
        let options = settings.agentStatus
        guard options.notify, options.remindAfter > 0 else { return nil }
        return TimeInterval(options.remindAfter)
    }

    /// An open ask holds the reminder of its record: its notice, with
    /// Allow and Deny, is the one on the screen.
    private var reminderHeld: (_ pane: String, _ id: String) -> Bool {
        { [asks = status.asks] pane, id in asks.token(pane: pane, id: id) != nil }
    }

    /// One timer for the tab's next reminder, set again when the due time
    /// moved; none while no blocked record waits for one.
    private func scheduleReminder() {
        let now = ProcessInfo.processInfo.systemUptime
        let due = remindAfter.flatMap { status.agent.nextReminder(after: $0, at: now, held: reminderHeld) }
        guard due != status.reminderDue else { return }
        status.reminder?.cancel()
        status.reminder = nil
        status.reminderDue = due
        guard let due else { return }
        let remind = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.remindNow() } }
        status.reminder = remind
        DispatchQueue.main.asyncAfter(deadline: .now() + max(due - now, 0), execute: remind)
    }

    /// The timer: the reminder due now, decided as a notice is. When the tab
    /// is in front and the record is a pane's, tmux says first whether its
    /// client shows the pane; `reminderDue` stays meanwhile, so the same
    /// time sets no second timer.
    func remindNow(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        status.reminder = nil
        guard let after = remindAfter, let due = status.agent.dueReminder(after: after, at: now, held: reminderHeld)
        else {
            status.reminderDue = nil
            return scheduleReminder()
        }
        guard agentInFront, due.pane != nil, let paneSights else {
            return remind(due, after: after, at: now, sight: nil)
        }
        paneSights.look(server: tabColor.host) { [weak self] sight in
            self?.remind(due, after: after, at: now, sight: sight)
        }
    }

    private func remind(_ due: (pane: String?, id: String), after: TimeInterval, at now: TimeInterval, sight: TmuxPaneSight?) {
        status.reminderDue = nil
        if !reminderHeld(due.pane ?? "", due.id) {
            let inFront = TmuxPaneSight.sees(tab: agentInFront, pane: due.pane, sight: sight, session: tabColor.session)
            if let notice = status.agent.remind(
                pane: due.pane, id: due.id, after: after, at: now, inFront: inFront,
                notify: settings.agentStatus.notify)
            {
                show(notice)
            }
        }
        scheduleReminder()
    }

    /// A reply from the agents view or `ctl reply` reached the record `id`
    /// of `pane`: it gets no reminder until it changes.
    func agentReplied(pane: String?, id: String) {
        status.agent.replied(pane: pane, id: id)
        scheduleReminder()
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

    /// The person dismissed a record in the agents view.
    func dismissAgent(pane: String?, id: String) {
        if status.agent.dismiss(pane: pane, id: id) { agentStatusChanged() }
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
        scheduleReminder()
    }

    /// Done and error records wait for the window to become key.
    func waitForAgentShown() {
        guard status.agent.waitsToBeShown, status.agentShownObserver == nil, let window else { return }
        status.agentShownObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.agentStatusShown() } }
    }

    private func agentStatusChanged() {
        settleAsks()
        scheduleReminder()
        showTitle()
        waitForAgentShown()
        status.onChange?()
        // For `ctl wait status=`: showing the tab or a reload changes the
        // status with no output.
        onChange?()
    }
}
