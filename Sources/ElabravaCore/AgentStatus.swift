import Foundation

/// What `[agent_status]` turns on.
public struct AgentStatusOptions: Sendable, Equatable {
    /// Take a program's status reports (OSC 7501) and answer its query;
    /// false drops them, so a program that asks sees no support.
    public var enabled: Bool
    /// A notification when a program in a tab that is not in front
    /// becomes blocked or done.
    public var notify: Bool
    /// An item in the menu bar that counts the programs by state and lists
    /// them (`Agents`); hidden while no program reports.
    public var menuBar: Bool
    /// Seconds a record stays blocked before one more notice
    /// (`AgentStatusWatch.remind`); 0 for none.
    public var remindAfter: Int

    /// The values `remind_after` takes besides 0: a minute to a day.
    public static let remindAfterRange = 60...86_400

    public init(enabled: Bool, notify: Bool, menuBar: Bool = false, remindAfter: Int = 0) {
        self.enabled = enabled
        self.notify = notify
        self.menuBar = menuBar
        self.remindAfter = remindAfter
    }
}

/// One program status report (OSC 7501), which libghostty-vt parses and
/// checks: what a program (a coding agent, a build, a deploy) says it is
/// doing. The format is `ESC ] 7501 ; state=blocked:kind=permission:app=claude:msg=<base64> ST`;
/// `title` and `msg` are base64, `id` names a record ("build/test" is a
/// child of "build") and `progress` is a percent.
public struct AgentReport: Sendable, Equatable {
    /// The states, by the names of the protocol and `ctl list`.
    public enum State: String, Sendable, CaseIterable {
        /// At rest, at its own prompt.
        case idle
        /// Running on its own.
        case working
        /// Finished, and the result waits for the person.
        case done
        /// Cannot go on until the person does something (`kind`).
        case blocked
        /// Failed and stopped.
        case error
        /// Not a state: removes the record with the report's id and every
        /// record beneath it; with no id, every record.
        case clear
    }

    /// What a blocked program needs from the person.
    public enum Kind: String, Sendable, CaseIterable {
        /// Approval, such as "Apply these changes?".
        case permission
        /// An answer to type.
        case question
        /// A login, a password or a token.
        case auth
    }

    public var state: State
    /// Only for `blocked`; nil when the program did not say.
    public var kind: Kind?
    /// 0 to 100, for `working` and `blocked`; nil when none came.
    public var percent: Int?
    /// The record; empty for the program itself.
    public var id: String
    /// A name for machines ("cargo", "claude-code"); empty when none came.
    public var app: String
    /// A short label for people.
    public var title: String
    /// One line for people: what it does, waits for or finished.
    public var message: String

    /// A report; the text loses its invisible formatting (`ProgramText.cleaned`).
    public init(
        _ state: State, kind: Kind? = nil, percent: Int? = nil, id: String = "", app: String = "", title: String = "",
        message: String = ""
    ) {
        self.state = state
        self.kind = state == .blocked ? kind : nil
        self.percent = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        self.id = id
        self.app = ProgramText.cleaned(app)
        self.title = ProgramText.cleaned(title)
        self.message = ProgramText.cleaned(message)
    }

    /// The mark in the tab's title: "●" working, "✓" done, "✋" blocked for
    /// permission (or no kind), "❓" for a question, "🔑" for a login, "❗"
    /// error; idle has none.
    public var mark: String {
        switch state {
        case .idle, .clear: ""
        case .working: "●"
        case .done: "✓"
        case .error: "❗"
        case .blocked:
            switch kind {
            case .question: "❓"
            case .auth: "🔑"
            case .permission, nil: "✋"
            }
        }
    }

    /// How much the state asks of the person: the tab shows its most
    /// urgent record.
    var urgency: Int {
        switch state {
        case .blocked: 4
        case .error: 3
        case .working: 2
        case .done: 1
        case .idle, .clear: 0
        }
    }

    /// As `ctl list` gives it; the text that did not come is null.
    public var json: JSON {
        func text(_ value: String) -> JSON { value.isEmpty ? .null : .string(value) }
        return [
            "state": .string(state.rawValue), "kind": kind.map { .string($0.rawValue) } ?? .null,
            "percent": percent.map { .int($0) } ?? .null, "id": .string(id), "app": text(app), "title": text(title),
            "message": text(message),
        ]
    }
}

/// One tab's program status records, kept as the protocol says: one record
/// per id, each report replaces its record whole, `clear` removes a record
/// and the ones beneath it, a record without an app takes its nearest
/// ancestor's, at most `limit` records (the one updated longest ago goes).
/// A new prompt removes the idle, working and blocked records, and the end
/// of the program that had the terminal the working and blocked ones; the
/// tab's own done and error records stay until the tab is shown. A tmux
/// pane's done and error records stay after that too, as seen: the tab's
/// mark leaves them out, and the agents view keeps listing them until the
/// pane reports again, clears them or closes. Times are seconds on one
/// clock (`systemUptime`).
public struct AgentStatusWatch: Sendable, Equatable {
    /// The most records a tab keeps; the protocol asks for 64 to 256.
    public static let limit = 256
    /// The least time between two notifications of one tab; a blocked
    /// record waits only for an earlier blocked one, so a done does not
    /// hide it. A notice this holds back is not lost: it comes when the
    /// time is over (`heldUntil`), for what the tab says then.
    public static let notifyInterval: TimeInterval = 3

    /// What to tell the person: a program became blocked or done in a tab
    /// that is not in front.
    public struct Notice: Sendable, Equatable {
        public var report: AgentReport
        /// The tmux pane the record came for (`status` with `pane`), so a
        /// click on the notification shows it; nil for the tab's own.
        public var pane: String?
        /// One more notice for a record that stayed blocked (`remind`).
        public var reminder: Bool

        public init(report: AgentReport, pane: String? = nil, reminder: Bool = false) {
            self.report = report
            self.pane = pane
            self.reminder = reminder
        }

        /// The notification's title and body. The text comes from the
        /// program, so the body says which tab of Elabrava it came from.
        /// The program's name and the tab's title are isolated (FSI, PDI):
        /// a right-to-left name does not turn the whole line right to left.
        /// A reminder's title starts with "Still waiting: ".
        public func text(tab: String) -> (title: String, body: String) {
            let name = [report.title, report.app].first { !$0.isEmpty }.map(Self.isolated) ?? "A program"
            let said =
                switch (report.state, report.kind) {
                case (.blocked, .permission?): "\(name) asks for permission"
                case (.blocked, .question?): "\(name) asks a question"
                case (.blocked, .auth?): "\(name) needs you to log in"
                case (.blocked, _): "\(name) needs you"
                default: "\(name) is done"
                }
            let title = reminder ? "Still waiting: \(said)" : said
            let message = report.message.count > 200 ? report.message.prefix(199) + "…" : report.message
            let place = tab.isEmpty ? "In an Elabrava tab." : "In the Elabrava tab “\(Self.isolated(tab))”."
            return (title, [message, place].filter { !$0.isEmpty }.joined(separator: "\n"))
        }

        /// The text in a first strong isolate: its direction comes from its
        /// own first letter and does not reach the words around it.
        static func isolated(_ text: String) -> String { "\u{2068}\(text)\u{2069}" }
    }

    /// What one report did.
    public struct Change: Sendable, Equatable {
        /// The tab's status (`current`) or its records changed.
        public var changed: Bool
        /// A notification to show; nil for none.
        public var notice: Notice?
    }

    /// A record's key: its pane ("" for the tab's own records) and its id.
    /// A pane's records are apart from the tab's and from another pane's,
    /// so two agents in two windows of one tmux session are two records.
    private struct Key: Sendable, Hashable, Comparable {
        var pane: String
        var id: String

        static func < (a: Key, b: Key) -> Bool { (a.pane, a.id) < (b.pane, b.id) }
    }

    private struct Record: Sendable, Equatable {
        var report: AgentReport
        var updated: Int
        /// When the record took its state.
        var since: TimeInterval
        /// A pane's done or error record the person has seen (`shown`).
        var seen = false
        /// The pane's options a record came from (`adopt`); nil for a report.
        var option: TmuxAgentOptions.Record?
        /// When it took its state, kind and message: a blocked record's
        /// reminder counts from it.
        var asked: TimeInterval
        /// Its reminder came, was not needed (the person saw its place) or
        /// is not wanted (a reply answered it).
        var reminded = false

        /// Whether `report` asks what this record asked: the same state,
        /// kind and message, so it keeps its question's time.
        func asks(_ report: AgentReport) -> Bool {
            self.report.state == report.state && self.report.kind == report.kind
                && self.report.message == report.message
        }
    }

    /// One record, with the pane it came for and the time it took its state.
    public struct Entry: Sendable, Equatable {
        /// The record, with the app it takes from an ancestor.
        public var report: AgentReport
        /// The tmux pane it came for (`status` with `pane`); nil for the
        /// tab's own.
        public var pane: String?
        /// When it took its state, on the clock of `receive`: a report in
        /// the same state (a new percent, a new message) keeps the time.
        public var since: TimeInterval
        /// A pane's done or error record the person has seen: still listed,
        /// but no longer in the tab's mark (`shown`).
        public var seen: Bool

        public init(report: AgentReport, pane: String? = nil, since: TimeInterval, seen: Bool = false) {
            self.report = report
            self.pane = pane
            self.since = since
            self.seen = seen
        }
    }

    private var records: [Key: Record] = [:]
    /// Counts the reports, to order the records by their last update.
    private var sequence = 0
    /// When the last notice came, and what it said.
    private struct Sent: Sendable, Equatable {
        var at: TimeInterval
        var report: AgentReport
    }

    private var lastNotice: Sent?
    /// A notice waits for the end of the interval (`releaseHeld`).
    private var held = false
    /// The reports of panes whose notice waits for tmux to say whether the
    /// person sees the pane (`sighted`).
    private var awaiting: [Key: AgentReport] = [:]

    public init() {}

    /// Every record by id, each with the app it takes from an ancestor.
    public var all: [AgentReport] { records.keys.sorted().compactMap(report) }

    /// Every record with its pane and the time it took its state, in the
    /// order of `all`.
    public var entries: [Entry] {
        records.keys.sorted().compactMap { key in
            report(key).map {
                Entry(
                    report: $0, pane: key.pane.isEmpty ? nil : key.pane, since: records[key]!.since,
                    seen: records[key]!.seen)
            }
        }
    }

    /// What the tab shows: its most urgent record that was not seen, the
    /// one updated last among equals; nil with none.
    public var current: AgentReport? { currentKey.flatMap(report) }

    /// The key of `current`.
    private var currentKey: Key? {
        records.filter { !$0.value.seen }
            .max { ($0.value.report.urgency, $0.value.updated) < ($1.value.report.urgency, $1.value.updated) }?.key
    }

    /// A report from the program, or for the tmux `pane` that `status`
    /// names. `inFront` when the person sees the record's place: the tab,
    /// and for a pane's record the pane in the tab's tmux client
    /// (`TmuxPaneSight.sees`); nil when the tab is in front but tmux has not
    /// said yet whether its client shows the pane: the record changes now
    /// and its notice waits for `sighted`. `notify` from `[agent_status]
    /// notify`. A record that becomes blocked or done (or says a new kind
    /// or message while it is) notifies once, at most once in
    /// `notifyInterval` (a blocked record only after an earlier blocked
    /// one), and only where the person does not look. A `clear` reaches
    /// only the records of its own pane, or the tab's own.
    public mutating func receive(
        _ report: AgentReport, pane: String? = nil, at now: TimeInterval, inFront: Bool?, notify: Bool
    ) -> Change {
        let before = (entries, current)
        let pane = pane ?? ""
        if report.state == .clear {
            _ = remove(keys: { key in
                key.pane == pane && (report.id.isEmpty || key.id == report.id || key.id.hasPrefix(report.id + "/"))
            })
            return Change(changed: (entries, current) != before, notice: nil)
        }
        let key = Key(pane: pane, id: report.id)
        let kept = records[key]
        let old = kept?.report
        sequence += 1
        let since = kept.flatMap { $0.report.state == report.state ? $0.since : nil } ?? now
        let same = kept.map { $0.asks(report) } ?? false
        records[key] = Record(
            report: report, updated: sequence, since: since, asked: same ? kept!.asked : now,
            reminded: same && kept!.reminded)
        if records.count > Self.limit, let oldest = records.min(by: { $0.value.updated < $1.value.updated }) {
            records[oldest.key] = nil
        }
        let changed = (entries, current) != before
        guard notify, inFront != true, report.state == .blocked || report.state == .done,
            old?.state != report.state || old?.kind != report.kind || old?.message != report.message
        else { return Change(changed: changed, notice: nil) }
        guard inFront == false else {
            // Not known yet: only a pane's sight is asked.
            if !pane.isEmpty { awaiting[key] = report }
            return Change(changed: changed, notice: nil)
        }
        return Change(changed: changed, notice: send(key, at: now))
    }

    /// The panes whose notice waits for `sighted`.
    public var awaitedPanes: Set<String> { Set(awaiting.keys.map(\.pane)) }

    /// tmux said whether the person sees `pane` (`TmuxPaneSight.sees`, the
    /// tab's rule when tmux did not answer): the notice its reports waited
    /// for comes when they do not see it and the record is still the
    /// report that asked, within the interval as `receive` gives one.
    public mutating func sighted(pane: String, seen: Bool, at now: TimeInterval, notify: Bool) -> Notice? {
        let keys = awaiting.keys.filter { $0.pane == pane }.sorted()
        var notice: Notice?
        for key in keys {
            let report = awaiting.removeValue(forKey: key)
            guard notify, !seen, records[key]?.report == report, let sent = send(key, at: now) else { continue }
            notice = notice ?? sent
        }
        return notice
    }

    /// The record `id` of `pane` (nil or "": the tab's own), with its app.
    public func record(pane: String?, id: String) -> AgentReport? { report(Key(pane: pane ?? "", id: id)) }

    /// Whether a notice for the record `id` of `pane` may still come: it
    /// waits for tmux (`sighted`), or the interval held a notice back and
    /// the record is the one `releaseHeld` would tell now.
    public func noticeWaits(pane: String?, id: String) -> Bool {
        let key = Key(pane: pane ?? "", id: id)
        return awaiting[key] != nil || (held && currentKey == key)
    }

    /// The pane of the record `releaseHeld` would tell; nil for the tab's
    /// own or none.
    public var currentPane: String? { currentKey.flatMap { $0.pane.isEmpty ? nil : $0.pane } }

    /// A notice for the record of `key` now, or nil when the interval holds
    /// it back for `releaseHeld`.
    private mutating func send(_ key: Key, at now: TimeInterval) -> Notice? {
        guard let report = report(key) else { return nil }
        if let lastNotice, now - lastNotice.at < Self.notifyInterval, now >= lastNotice.at,
            report.state == .done || lastNotice.report.state == .blocked
        {
            held = true
            return nil
        }
        lastNotice = Sent(at: now, report: report)
        return Notice(report: report, pane: key.pane.isEmpty ? nil : key.pane)
    }

    /// tmux's pane options (`TmuxAgentOptions`) of the panes this tab
    /// shows, by pane, each with when it took its state on the clock of
    /// `receive`. Each becomes its pane's record with no id, unless that
    /// record came by a report and took its state at or after the options'
    /// time. A record that came from options goes when its pane's options
    /// do; one that came by a report keeps its own end rules. The same
    /// options again change nothing, so a seen record stays seen. True when
    /// a record changed.
    @discardableResult
    public mutating func adopt(_ options: [String: (record: TmuxAgentOptions.Record, since: TimeInterval)]) -> Bool {
        let records = records
        var changed = remove(keys: { $0.id.isEmpty && records[$0]!.option != nil && options[$0.pane] == nil })
        for (pane, option) in options.sorted(by: { $0.key < $1.key }) {
            let key = Key(pane: pane, id: "")
            if let kept = self.records[key], kept.option == option.record || (kept.option == nil && kept.since >= option.since) {
                continue
            }
            sequence += 1
            let kept = self.records[key]
            let same = kept.map { $0.asks(option.record.report) } ?? false
            self.records[key] = Record(
                report: option.record.report, updated: sequence, since: option.since, option: option.record,
                asked: same ? kept!.asked : option.since, reminded: same && kept!.reminded)
            changed = true
        }
        while self.records.count > Self.limit, let oldest = self.records.min(by: { $0.value.updated < $1.value.updated }) {
            self.records[oldest.key] = nil
        }
        return changed
    }

    /// When the notice the interval held back is due; nil when none waits.
    public var heldUntil: TimeInterval? {
        guard held, let lastNotice else { return nil }
        return lastNotice.at + Self.notifyInterval
    }

    /// The interval is over: the notice it held back comes now, for the
    /// tab's status then (`current`), when that is still blocked or done,
    /// is not what the last notice said, and the tab is still behind.
    /// Before `heldUntil` it waits on and gives nil.
    public mutating func releaseHeld(at now: TimeInterval, inFront: Bool, notify: Bool) -> Notice? {
        guard let due = heldUntil, now >= due || now < due - Self.notifyInterval else { return nil }
        held = false
        guard notify, !inFront, let key = currentKey, let current = report(key),
            current.state == .blocked || current.state == .done, current != lastNotice?.report
        else { return nil }
        lastNotice = Sent(at: now, report: current)
        return Notice(report: current, pane: key.pane.isEmpty ? nil : key.pane)
    }

    /// A record that waits for its reminder: blocked, not reminded, and not
    /// held (`held`: an open `ask` for it, by pane, "" for the tab's own,
    /// and id). The earliest due first.
    private func waitingReminders(after: TimeInterval, held: (_ pane: String, _ id: String) -> Bool) -> [(
        key: Key, due: TimeInterval
    )] {
        records.filter { key, record in
            record.report.state == .blocked && !record.reminded && !held(key.pane, key.id)
        }
        .map { (key: $0.key, due: $0.value.asked + after) }
        .sorted { ($0.due, $0.key) < ($1.due, $1.key) }
    }

    /// The end of the interval a reminder waits for: an earlier blocked
    /// notice's, as for any blocked notice; nil when none holds it.
    private func intervalEnd(at now: TimeInterval) -> TimeInterval? {
        guard let lastNotice, lastNotice.report.state == .blocked, now >= lastNotice.at,
            now - lastNotice.at < Self.notifyInterval
        else { return nil }
        return lastNotice.at + Self.notifyInterval
    }

    /// When the next reminder is due, `after` seconds after its record
    /// took its state, kind and message (`[agent_status] remind_after`),
    /// or at the end of the interval of an earlier blocked notice; nil when
    /// no blocked record waits for one. `held` as for `dueReminder`.
    public func nextReminder(
        after: TimeInterval, at now: TimeInterval, held: (_ pane: String, _ id: String) -> Bool
    ) -> TimeInterval? {
        guard let due = waitingReminders(after: after, held: held).first?.due else { return nil }
        return max(due, intervalEnd(at: now) ?? due)
    }

    /// The record whose reminder is due at `now`, by its pane (nil for the
    /// tab's own) and id; nil while none is, or the interval holds it.
    /// `held` takes a pane ("" for the tab's own) and an id, and is true
    /// while the record's reminder waits (an open `ask` for it).
    public func dueReminder(
        after: TimeInterval, at now: TimeInterval, held: (_ pane: String, _ id: String) -> Bool
    ) -> (pane: String?, id: String)? {
        guard intervalEnd(at: now) == nil, let first = waitingReminders(after: after, held: held).first,
            first.due <= now
        else { return nil }
        return (first.key.pane.isEmpty ? nil : first.key.pane, first.key.id)
    }

    /// The reminder of the record `id` of `pane` (from `dueReminder`): when
    /// the record still waits for it at `now`, it is spent, and its notice
    /// comes when the person does not see its place and `notify` is on.
    public mutating func remind(
        pane: String?, id: String, after: TimeInterval, at now: TimeInterval, inFront: Bool, notify: Bool
    ) -> Notice? {
        let key = Key(pane: pane ?? "", id: id)
        guard let record = records[key], record.report.state == .blocked, !record.reminded,
            record.asked + after <= now, intervalEnd(at: now) == nil
        else { return nil }
        records[key]!.reminded = true
        guard notify, !inFront, let report = report(key) else { return nil }
        lastNotice = Sent(at: now, report: report)
        return Notice(report: report, pane: pane, reminder: true)
    }

    /// A reply answered the record `id` of `pane`: it gets no reminder
    /// until it changes.
    public mutating func replied(pane: String?, id: String) {
        records[Key(pane: pane ?? "", id: id)]?.reminded = true
    }

    /// A new shell prompt: the program that reported has ended, so its idle,
    /// working and blocked records go. True when one went.
    @discardableResult
    public mutating func promptStarted() -> Bool {
        remove { [.idle, .working, .blocked].contains($0.state) }
    }

    /// The program that had the terminal ended (`ForegroundWatch`), with no
    /// shell integration to say so: its working and blocked records go, as
    /// nothing will clear them now; done and error wait to be seen. A tmux
    /// pane's records stay: their program is not in the tab's group. True
    /// when one went.
    @discardableResult
    public mutating func programEnded() -> Bool {
        let records = records
        return remove(keys: { $0.pane.isEmpty && [.working, .blocked].contains(records[$0]!.report.state) })
    }

    /// The tab is shown: the person has seen the done and error records.
    /// The tab's own go; a pane's stay as seen, so the agents view lists
    /// the agent until its pane reports again, clears or closes. A held
    /// notice has nothing more to tell. True when one went or was seen.
    @discardableResult
    public mutating func shown() -> Bool {
        held = false
        let before = records
        let gone = remove(keys: { $0.pane.isEmpty && [.done, .error].contains(before[$0]!.report.state) })
        var seen = false
        for (key, record) in records where !record.seen && [.done, .error].contains(record.report.state) {
            records[key]!.seen = true
            seen = true
        }
        return gone || seen
    }

    /// Whether a record waits for the tab to be shown (`shown`).
    public var waitsToBeShown: Bool {
        records.values.contains { !$0.seen && [.done, .error].contains($0.report.state) }
    }

    /// Every record goes (`[agent_status] enabled` turned off). True when one went.
    @discardableResult
    public mutating func clear() -> Bool { remove(keys: { _ in true }) }

    /// tmux listed its panes: the records of a pane it no longer has go,
    /// since nothing will report for that pane again. True when one went.
    @discardableResult
    public mutating func keepPanes(_ panes: Set<String>) -> Bool {
        remove(keys: { !$0.pane.isEmpty && !panes.contains($0.pane) })
    }

    /// The person dismissed the record `id` of `pane` (nil: the tab's own)
    /// in the agents view: it goes, and only it, whatever its state. True
    /// when it was there.
    @discardableResult
    public mutating func dismiss(pane: String?, id: String) -> Bool {
        let key = Key(pane: pane ?? "", id: id)
        return remove(keys: { $0 == key })
    }

    /// Removes the records that pass; true when one went.
    private mutating func remove(where gone: (AgentReport) -> Bool) -> Bool {
        let records = records
        return remove(keys: { gone(records[$0]!.report) })
    }

    /// Removes the records whose key passes; true when one went.
    private mutating func remove(keys gone: (Key) -> Bool) -> Bool {
        let keys = records.keys.filter(gone)
        for key in keys { records[key] = nil }
        return !keys.isEmpty
    }

    /// The record of `key` with its app, or its nearest ancestor's in the
    /// same pane when it has none ("build/test" asks "build", then the
    /// root).
    private func report(_ key: Key) -> AgentReport? {
        guard var report = records[key]?.report else { return nil }
        var parent = key.id
        while report.app.isEmpty, !parent.isEmpty {
            parent = parent.range(of: "/", options: .backwards).map { String(parent[..<$0.lowerBound]) } ?? ""
            report.app = records[Key(pane: key.pane, id: parent)]?.report.app ?? ""
        }
        return report
    }

    /// As `ctl list` gives it: the current record, and every record; null
    /// with none.
    public var json: JSON {
        guard var status = current?.json.object else { return .null }
        status["records"] = .array(all.map(\.json))
        return .object(status)
    }
}

extension Tabs {
    /// A tab's title with its state in front: the program status's mark
    /// (`AgentReport.mark`), then `title(_:progress:bell:)`.
    public static func title(
        _ programTitle: String, progress: ProgressReport?, bell: Bool, agent: AgentReport?
    ) -> String {
        let rest = title(programTitle, progress: progress, bell: bell)
        guard let mark = agent?.mark, !mark.isEmpty else { return rest }
        return "\(mark) \(rest)"
    }
}
