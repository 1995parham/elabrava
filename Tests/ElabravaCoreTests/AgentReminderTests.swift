import Foundation
import Testing

@testable import ElabravaCore

/// `[agent_status] remind_after`: one more notice for a record that stays
/// blocked, on a given clock.
@Suite struct AgentReminderTests {
    /// No open ask holds a reminder.
    private let free: (String, String) -> Bool = { _, _ in false }

    /// The record whose reminder is due, as "pane id" ("-" for the tab's own).
    private func due(_ watch: AgentStatusWatch, at now: TimeInterval) -> String? {
        watch.dueReminder(after: 60, at: now, held: free).map { "\($0.pane ?? "-") \($0.id)" }
    }

    private func next(_ watch: AgentStatusWatch, at now: TimeInterval) -> TimeInterval? {
        watch.nextReminder(after: 60, at: now, held: free)
    }

    @Test func theSettingsTakeRemindAfter() {
        #expect(Settings.defaults.agentStatus.remindAfter == 0)
        func read(_ value: String) -> Settings { Settings(config: ConfigFile(text: "[agent_status]\nremind_after = \(value)\n")) }
        #expect(read("600").agentStatus.remindAfter == 600)
        #expect(read("60").agentStatus.remindAfter == 60)
        #expect(read("86400").agentStatus.remindAfter == 86400)
        #expect(read("0").refused.isEmpty)
        for bad in ["59", "86401", "-1", "90.5", #""10m""#] {
            let settings = read(bad)
            #expect(settings.agentStatus.remindAfter == 0)
            #expect(settings.refused == ["agent_status.remind_after"])
        }
    }

    @Test func aRecordThatStaysBlockedRemindsOnce() {
        var watch = AgentStatusWatch()
        let blocked = AgentReport(.blocked, kind: .permission, app: "agent", message: "Run tests?")
        #expect(watch.receive(blocked, at: 10, inFront: false, notify: true).notice?.report == blocked)
        #expect(next(watch, at: 10) == 70)
        #expect(due(watch, at: 69) == nil)
        #expect(due(watch, at: 70) == "- ")
        #expect(watch.remind(pane: nil, id: "", after: 60, at: 69, inFront: false, notify: true) == nil)
        let reminder = watch.remind(pane: nil, id: "", after: 60, at: 70, inFront: false, notify: true)
        #expect(reminder == AgentStatusWatch.Notice(report: blocked, reminder: true))
        #expect(reminder?.text(tab: "").title == "Still waiting: \u{2068}agent\u{2069} asks for permission")
        #expect(reminder?.text(tab: "").body == "Run tests?\nIn an Elabrava tab.")
        #expect(next(watch, at: 70) == nil)
        #expect(watch.remind(pane: nil, id: "", after: 60, at: 71, inFront: false, notify: true) == nil)
        // The same report again does not start again.
        #expect(watch.receive(blocked, at: 80, inFront: false, notify: true).notice == nil)
        #expect(next(watch, at: 80) == nil)
        // A new message does.
        let push = AgentReport(.blocked, kind: .permission, app: "agent", message: "Push?")
        #expect(watch.receive(push, at: 100, inFront: false, notify: true).notice?.report == push)
        #expect(next(watch, at: 100) == 160)
        _ = watch.receive(AgentReport(.working, app: "agent"), at: 120, inFront: false, notify: true)
        #expect(next(watch, at: 120) == nil)
        let question = AgentReport(.blocked, kind: .question, app: "agent")
        #expect(watch.receive(question, at: 200, inFront: false, notify: true).notice?.report == question)
        #expect(next(watch, at: 200) == 260)
        // The person sees its place then: no notice, and it is spent.
        #expect(watch.remind(pane: nil, id: "", after: 60, at: 260, inFront: true, notify: true) == nil)
        #expect(next(watch, at: 260) == nil)
        // With notify off, none.
        var quiet = AgentStatusWatch()
        _ = quiet.receive(blocked, at: 0, inFront: false, notify: false)
        #expect(quiet.remind(pane: nil, id: "", after: 60, at: 60, inFront: false, notify: false) == nil)
        #expect(next(quiet, at: 60) == nil)
    }

    @Test func everyBlockedKindRemindsAndNothingElse() {
        for report in [AgentReport(.blocked), AgentReport(.blocked, kind: .auth)] {
            var watch = AgentStatusWatch()
            _ = watch.receive(report, at: 0, inFront: false, notify: true)
            #expect(watch.remind(pane: nil, id: "", after: 60, at: 60, inFront: false, notify: true)?.report == report)
        }
        for state in [AgentReport.State.working, .done, .error, .idle] {
            var watch = AgentStatusWatch()
            _ = watch.receive(AgentReport(state), at: 0, inFront: false, notify: true)
            #expect(next(watch, at: 0) == nil)
            #expect(due(watch, at: 1000) == nil)
        }
        // The first notice did not go (the tab was in front): the reminder still comes.
        var seen = AgentStatusWatch()
        #expect(seen.receive(AgentReport(.blocked), at: 10, inFront: true, notify: true).notice == nil)
        #expect(seen.remind(pane: nil, id: "", after: 60, at: 70, inFront: false, notify: true) != nil)
    }

    @Test func aReminderKeepsTheThreeSecondLimit() {
        var watch = AgentStatusWatch()
        let a = AgentReport(.blocked, id: "a", app: "agent")
        let b = AgentReport(.blocked, id: "b", app: "agent")
        #expect(watch.receive(a, at: 0, inFront: false, notify: true).notice != nil)
        #expect(watch.receive(b, at: 59, inFront: false, notify: true).notice != nil)
        // `a`'s reminder is due at 60, after `b`'s notice at 59.
        #expect(due(watch, at: 60) == nil)
        #expect(next(watch, at: 60) == 62)
        #expect(watch.remind(pane: nil, id: "a", after: 60, at: 60, inFront: false, notify: true) == nil)
        #expect(due(watch, at: 62) == "- a")
        #expect(watch.remind(pane: nil, id: "a", after: 60, at: 62, inFront: false, notify: true)?.report == a)
        // A blocked notice right after it is held back.
        let c = AgentReport(.blocked, id: "c", app: "agent")
        #expect(watch.receive(c, at: 63, inFront: false, notify: true).notice == nil)
        #expect(watch.heldUntil == 65)
        #expect(due(watch, at: 119) == "- b")
        #expect(watch.remind(pane: nil, id: "b", after: 60, at: 119, inFront: false, notify: true)?.report == b)
    }

    @Test func aRecordFromOptionsCountsFromItsSince() {
        let options = TmuxAgentOptions.Record(report: AgentReport(.blocked, kind: .permission, app: "claude-code"), since: 1)
        var watch = AgentStatusWatch()
        watch.adopt(["%3": (options, 40)])
        #expect(next(watch, at: 41) == 100)
        // The same options again keep it.
        watch.adopt(["%3": (options, 41)])
        #expect(next(watch, at: 42) == 100)
        // A report that asks the same keeps it; one with a new message starts again.
        var same = watch
        _ = same.receive(
            AgentReport(.blocked, kind: .permission, app: "claude-code"), pane: "%3", at: 90, inFront: false, notify: true)
        #expect(next(same, at: 90) == 100)
        _ = watch.receive(
            AgentReport(.blocked, kind: .permission, app: "claude-code", message: "Edit?"), pane: "%3", at: 90,
            inFront: false, notify: true)
        #expect(next(watch, at: 90) == 150)
        #expect(due(watch, at: 150) == "%3 ")
    }

    @Test func anAskOrAReplyHoldsTheReminder() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.blocked, kind: .permission), pane: "%1", at: 0, inFront: false, notify: true)
        _ = watch.receive(AgentReport(.blocked, kind: .question), pane: "%2", at: 10, inFront: false, notify: true)
        let asking: (String, String) -> Bool = { pane, _ in pane == "%1" }
        #expect(watch.nextReminder(after: 60, at: 10, held: asking) == 70)
        #expect(watch.dueReminder(after: 60, at: 60, held: asking) == nil)
        #expect(watch.dueReminder(after: 60, at: 70, held: asking)?.pane == "%2")
        // A reply to `%2` spends its reminder until it changes.
        watch.replied(pane: "%2", id: "")
        #expect(watch.nextReminder(after: 60, at: 10, held: asking) == nil)
        #expect(next(watch, at: 10) == 60)
        _ = watch.receive(
            AgentReport(.blocked, kind: .question, message: "Which one?"), pane: "%2", at: 80, inFront: false, notify: true)
        #expect(watch.nextReminder(after: 60, at: 80, held: asking) == 140)
    }
}
