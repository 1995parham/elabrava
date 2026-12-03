import Foundation

/// What `[agent_status]` turns on.
public struct AgentStatusOptions: Sendable, Equatable {
    /// Take a program's status reports (OSC 7501) and answer its query;
    /// false drops them, so a program that asks sees no support.
    public var enabled: Bool
    /// A notification when a program in a tab that is not in front
    /// becomes blocked or done.
    public var notify: Bool

    public init(enabled: Bool, notify: Bool) {
        self.enabled = enabled
        self.notify = notify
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

    /// A report; the text loses its invisible formatting (`cleaned`).
    public init(
        _ state: State, kind: Kind? = nil, percent: Int? = nil, id: String = "", app: String = "", title: String = "",
        message: String = ""
    ) {
        self.state = state
        self.kind = state == .blocked ? kind : nil
        self.percent = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        self.id = id
        self.app = Self.cleaned(app)
        self.title = Self.cleaned(title)
        self.message = Self.cleaned(message)
    }

    /// The text without control characters and invisible formatting (the
    /// direction overrides and isolates, the zero-width characters), as the
    /// library asks of text shown outside the terminal, and without white
    /// space at its ends. The zero-width non-joiner stays: Persian needs it.
    public static func cleaned(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control: scalars.append(" ")
            case .format where scalar != "\u{200C}": continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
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
/// of the program that had the terminal the working and blocked ones; done and
/// error stay until the tab is shown. Times are seconds on one clock
/// (`systemUptime`).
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

        /// The notification's title and body. The text comes from the
        /// program, so the body says which tab of Elabrava it came from.
        /// The program's name and the tab's title are isolated (FSI, PDI):
        /// a right-to-left name does not turn the whole line right to left.
        public func text(tab: String) -> (title: String, body: String) {
            let name = [report.title, report.app].first { !$0.isEmpty }.map(Self.isolated) ?? "A program"
            let title =
                switch (report.state, report.kind) {
                case (.blocked, .permission?): "\(name) asks for permission"
                case (.blocked, .question?): "\(name) asks a question"
                case (.blocked, .auth?): "\(name) needs you to log in"
                case (.blocked, _): "\(name) needs you"
                default: "\(name) is done"
                }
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

    private struct Record: Sendable, Equatable {
        var report: AgentReport
        var updated: Int
    }

    private var records: [String: Record] = [:]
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

    public init() {}

    /// Every record by id, each with the app it takes from an ancestor.
    public var all: [AgentReport] { records.keys.sorted().compactMap(report) }

    /// What the tab shows: its most urgent record, the one updated last
    /// among equals; nil with no record.
    public var current: AgentReport? {
        let best = records.values.max { ($0.report.urgency, $0.updated) < ($1.report.urgency, $1.updated) }
        return best.flatMap { report($0.report.id) }
    }

    /// A report from the program. `inFront` when the tab is the one the
    /// person sees; `notify` from `[agent_status] notify`. A record that
    /// becomes blocked or done (or says a new kind or message while it is)
    /// notifies once, at most once in `notifyInterval` (a blocked record
    /// only after an earlier blocked one), and only behind.
    public mutating func receive(_ report: AgentReport, at now: TimeInterval, inFront: Bool, notify: Bool) -> Change {
        let before = (all, current)
        if report.state == .clear {
            remove { report.id.isEmpty || $0.id == report.id || $0.id.hasPrefix(report.id + "/") }
            return Change(changed: (all, current) != before, notice: nil)
        }
        let old = records[report.id]?.report
        sequence += 1
        records[report.id] = Record(report: report, updated: sequence)
        if records.count > Self.limit, let oldest = records.values.min(by: { $0.updated < $1.updated }) {
            records[oldest.report.id] = nil
        }
        let changed = (all, current) != before
        guard notify, !inFront, report.state == .blocked || report.state == .done,
            old?.state != report.state || old?.kind != report.kind || old?.message != report.message
        else { return Change(changed: changed, notice: nil) }
        if let lastNotice, now - lastNotice.at < Self.notifyInterval, now >= lastNotice.at,
            report.state == .done || lastNotice.report.state == .blocked
        {
            held = true
            return Change(changed: changed, notice: nil)
        }
        let notice = Notice(report: self.report(report.id) ?? report)
        lastNotice = Sent(at: now, report: notice.report)
        return Change(changed: changed, notice: notice)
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
        guard notify, !inFront, let current, current.state == .blocked || current.state == .done,
            current != lastNotice?.report
        else { return nil }
        lastNotice = Sent(at: now, report: current)
        return Notice(report: current)
    }

    /// A new shell prompt: the program that reported has ended, so its idle,
    /// working and blocked records go. True when one went.
    @discardableResult
    public mutating func promptStarted() -> Bool {
        remove { [.idle, .working, .blocked].contains($0.state) }
    }

    /// The program that had the terminal ended (`ForegroundWatch`), with no
    /// shell integration to say so: its working and blocked records go, as
    /// nothing will clear them now; done and error wait to be seen. True
    /// when one went.
    @discardableResult
    public mutating func programEnded() -> Bool {
        remove { [.working, .blocked].contains($0.state) }
    }

    /// The tab is shown: the person has seen the done and error records,
    /// which go, and a held notice has nothing more to tell. True when one
    /// went.
    @discardableResult
    public mutating func shown() -> Bool {
        held = false
        return remove { [.done, .error].contains($0.state) }
    }

    /// Whether a record waits for the tab to be shown (`shown`).
    public var waitsToBeShown: Bool { records.values.contains { [.done, .error].contains($0.report.state) } }

    /// Every record goes (`[agent_status] enabled` turned off). True when one went.
    @discardableResult
    public mutating func clear() -> Bool { remove { _ in true } }

    /// Removes the records that pass; true when one went.
    private mutating func remove(where gone: (AgentReport) -> Bool) -> Bool {
        let ids = records.values.filter { gone($0.report) }.map(\.report.id)
        for id in ids { records[id] = nil }
        return !ids.isEmpty
    }

    /// The record `id` with its app, or its nearest ancestor's when it has
    /// none ("build/test" asks "build", then the root).
    private func report(_ id: String) -> AgentReport? {
        guard var report = records[id]?.report else { return nil }
        var parent = id
        while report.app.isEmpty, !parent.isEmpty {
            parent = parent.range(of: "/", options: .backwards).map { String(parent[..<$0.lowerBound]) } ?? ""
            report.app = records[parent]?.report.app ?? ""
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
