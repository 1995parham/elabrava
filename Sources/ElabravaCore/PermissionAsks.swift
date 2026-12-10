import Foundation

/// One tab's permission requests that wait for the person (the control
/// socket's `ask`): each waits for a click on Allow, Always Allow (only
/// when the ask offers it) or Deny of its own notification, and answers
/// exactly once. Only the person's click (the notification's, or the tab
/// icon's popover) answers `allow`, `always`
/// or `deny` (`answer`); everything else that ends an ask
/// (its record changed, no notice went, a newer ask, the time, the tab
/// closing) answers `none`, so the agent shows its own prompt. Used from
/// one thread (the main one).
public final class PermissionAsks {
    /// What the person decided.
    public enum Decision: String, Sendable, Equatable {
        case allow
        /// Allow, and keep the rule the ask named (`always`) in the agent.
        case always
        case deny
        /// No decision here: the agent asks in its own prompt.
        case none
    }

    /// The notification's actions and its categories: an ask that offers
    /// Always Allow has a category of its own.
    public static let category = "elabrava.permission"
    public static let alwaysCategory = "elabrava.permission.always"
    public static let allowAction = "elabrava.allow"
    public static let alwaysAction = "elabrava.always"
    public static let denyAction = "elabrava.deny"

    /// The decision of a click on a notification's action: Allow, Always
    /// Allow and Deny decide; the notification itself (the default action) and its
    /// dismissal give the question back to the agent.
    public static func decision(forAction action: String) -> Decision {
        switch action {
        case allowAction: .allow
        case alwaysAction: .always
        case denyAction: .deny
        default: .none
        }
    }

    /// The notice's body for an ask that offers Always Allow: the rule it
    /// keeps, in its own isolate, on a line after the body.
    public static func body(_ body: String, always: String) -> String {
        "\(body)\nAlways Allow keeps the rule \(AgentStatusWatch.Notice.isolated(always))."
    }

    /// An ask that waits: the record it asked for, the rule Always Allow
    /// would keep (nil: it offers no Always Allow) and whether its notice went.
    private struct Waiting {
        var pane: String
        var id: String
        var always: String?
        var notified = false
        var reply: (Decision) -> Void
    }

    private var waiting: [String: Waiting] = [:]

    public init() {}

    /// The tokens of the asks that wait.
    public var tokens: Set<String> { Set(waiting.keys) }

    /// A new ask for the record `id` of `pane` (nil: the tab's own), named
    /// by `token`; with `always`, the rule its Always Allow keeps. An ask
    /// that waits for the same record answers `none` first; its token is
    /// given back, so its notification goes.
    public func open(
        token: String, pane: String?, id: String, always: String? = nil, reply: @escaping (Decision) -> Void
    ) -> [String] {
        let pane = pane ?? ""
        let earlier = waiting.filter { $0.value.pane == pane && $0.value.id == id }.map(\.key).sorted()
        for token in earlier { answer(token, .none) }
        waiting[token] = Waiting(pane: pane, id: id, always: always, reply: reply)
        return earlier
    }

    /// The rule the ask `token` offers to keep; nil when it offers no
    /// Always Allow or is not known.
    public func always(_ token: String) -> String? { waiting[token]?.always }

    /// The token of the ask that waits for the record `id` of `pane`.
    public func token(pane: String?, id: String) -> String? {
        waiting.first { $0.value.pane == (pane ?? "") && $0.value.id == id }?.key
    }

    /// The ask's notice went: it now waits for a click.
    public func notified(_ token: String) { waiting[token]?.notified = true }

    /// Answers the ask once; false when it has answered already or is not
    /// known, so a second click does nothing. An ask that offered no Always
    /// Allow answers `none` for `always`.
    @discardableResult
    public func answer(_ token: String, _ decision: Decision) -> Bool {
        guard let ask = waiting.removeValue(forKey: token) else { return false }
        ask.reply(decision == .always && ask.always == nil ? .none : decision)
        return true
    }

    /// Ends with `none` the asks whose record is no longer blocked for
    /// permission (`record` gives the record of a pane, "" for the tab's
    /// own, and an id), and the asks whose notice did not go and no longer
    /// waits (`noticeWaits`: held by the interval or waiting for tmux). The
    /// tokens of the asks it ended, whose notifications go.
    public func settle(
        record: (_ pane: String, _ id: String) -> AgentReport?, noticeWaits: (_ pane: String, _ id: String) -> Bool
    ) -> [String] {
        let ended = waiting.filter { _, ask in
            guard let report = record(ask.pane, ask.id), report.state == .blocked, report.kind == .permission else {
                return true
            }
            return !ask.notified && !noticeWaits(ask.pane, ask.id)
        }.map(\.key).sorted()
        for token in ended { answer(token, .none) }
        return ended
    }

    /// Every ask answers `none` (its tab closed); their tokens.
    public func endAll() -> [String] {
        let ended = waiting.keys.sorted()
        for token in ended { answer(token, .none) }
        return ended
    }
}
