import Foundation
import Testing

@testable import ElabravaCore

/// `ask`: a permission request from an agent's hook that waits for Allow or
/// Deny on its notice (`PermissionAsks`), and its parsing.
@Suite struct PermissionAsksTests {
    private func call(_ params: String) -> Control.Call? {
        try? Control.parse(#"{"id":1,"method":"ask","params":\#(params)}"#).get().call
    }

    @Test func anAskIsABlockedPermissionReportWithATime() {
        #expect(
            call(#"{"tab":2,"app":"claude-code","msg":"Allow Bash?"}"#)
                == .ask(
                    .tab(2), report: "state=blocked:kind=permission:app=claude-code:msg=QWxsb3cgQmFzaD8=", id: "",
                    always: nil, timeoutMilliseconds: 25000))
        #expect(
            call(#"{"pane":"%3","state":"blocked","kind":"permission","id":"a","timeout_ms":5000}"#)
                == .ask(
                    .pane("%3"), report: "state=blocked:kind=permission:id=a", id: "a", always: nil,
                    timeoutMilliseconds: 5000))
        #expect(call(#"{"tab":2}"#)?.tab == 2)
        #expect(call(#"{"pane":"%3"}"#)?.tab == nil)
        #expect(call(#"{"tab":1,"timeout_ms":0}"#) != nil)
        #expect(Control.methods.contains("ask"))
    }

    @Test func anAskMayNameTheRuleAlwaysAllowKeeps() {
        func always(_ value: String) -> String?? {
            guard case .ask(_, let report, _, let always, _) = call(#"{"tab":1,"always":\#(value)}"#) else { return nil }
            #expect(report == "state=blocked:kind=permission")
            return .some(always)
        }
        #expect(always(#""Bash(npm test:*)""#) == "Bash(npm test:*)")
        #expect(always(#"" a\tb\u202e ""#) == "a b")
        #expect(always(#""   ""#) == .some(nil))
        #expect(always("\"" + String(repeating: "x", count: 300) + "\"") == String(repeating: "x", count: 199) + "…")
        #expect(always("42") == nil)
        let request = try? ControlCommand.request(
            ["ask", "always=Bash(npm test:*), Read"], environment: ["ELABRAVA_TAB": "3"]
        ).get()
        #expect(request?.contains(#""always":"Bash(npm test:*), Read""#) == true)
    }

    @Test func anAskForAnythingElseIsRefused() {
        #expect(call(#"{"tab":1,"state":"done"}"#) == nil)
        #expect(call(#"{"tab":1,"kind":"question"}"#) == nil)
        #expect(call(#"{"tab":1,"timeout_ms":60001}"#) == nil)
        #expect(call(#"{"tab":1,"timeout_ms":-1}"#) == nil)
        #expect(call(#"{"tab":1,"timeout_ms":"5"}"#) == nil)
        #expect(call(#"{"tab":1,"app":"a:b"}"#) == nil)
        #expect(call(#"{"pane":"3"}"#) == nil)
        #expect(call(#"{}"#) == nil)
    }

    @Test func ctlAsksForThePaneInTmuxAndTheTabElsewhere() throws {
        let inTmux = try ControlCommand.request(
            ["ask", "app=claude-code", "msg=42"], environment: ["ELABRAVA_TAB": "3", "TMUX_PANE": "%7"]
        ).get()
        #expect(inTmux.contains(#""method":"ask""#))
        #expect(inTmux.contains(#""pane":"%7""#) && !inTmux.contains(#""tab""#))
        #expect(inTmux.contains(#""msg":"42""#))
        let plain = try ControlCommand.request(["ask", "timeout_ms=1000"], environment: ["ELABRAVA_TAB": "3"]).get()
        #expect(plain.contains(#""tab":3"#) && plain.contains(#""timeout_ms":1000"#))
    }

    /// Asks with their answers recorded.
    private final class Answers {
        var given: [String: [PermissionAsks.Decision]] = [:]
        func reply(_ token: String) -> (PermissionAsks.Decision) -> Void { { self.given[token, default: []].append($0) } }
    }

    @Test func anAskAnswersOnce() {
        let asks = PermissionAsks()
        let answers = Answers()
        #expect(asks.open(token: "a", pane: nil, id: "", reply: answers.reply("a")).isEmpty)
        #expect(asks.token(pane: nil, id: "") == "a")
        #expect(asks.answer("a", .allow))
        // A second click, or the time after it, does nothing.
        #expect(!asks.answer("a", .deny))
        #expect(!asks.answer("a", .none))
        #expect(!asks.answer("unknown", .allow))
        #expect(answers.given == ["a": [.allow]])
        #expect(asks.tokens.isEmpty)
    }

    @Test func aNewerAskForTheSameRecordEndsTheEarlier() {
        let asks = PermissionAsks()
        let answers = Answers()
        _ = asks.open(token: "a", pane: "%1", id: "", reply: answers.reply("a"))
        _ = asks.open(token: "b", pane: "%2", id: "", reply: answers.reply("b"))
        #expect(asks.open(token: "c", pane: "%1", id: "", reply: answers.reply("c")) == ["a"])
        #expect(answers.given == ["a": [.none]])
        #expect(asks.token(pane: "%1", id: "") == "c")
        #expect(asks.tokens == ["b", "c"])
        #expect(asks.answer("c", .deny))
        #expect(asks.endAll() == ["b"])
        #expect(answers.given == ["a": [.none], "b": [.none], "c": [.deny]])
    }

    @Test func anAskEndsWhenItsRecordChangesOrNoNoticeComes() {
        let asks = PermissionAsks()
        let answers = Answers()
        let blocked = AgentReport(.blocked, kind: .permission, app: "claude-code")
        var records: [String: AgentReport] = ["%1": blocked, "%2": blocked, "%3": blocked]
        var waits: Set<String> = ["%3"]
        func settle() -> [String] {
            asks.settle(record: { pane, _ in records[pane] }, noticeWaits: { pane, _ in waits.contains(pane) })
        }
        for pane in ["%1", "%2", "%3"] { _ = asks.open(token: pane, pane: pane, id: "", reply: answers.reply(pane)) }
        asks.notified("%1")
        // %2's notice did not go and does not wait: the agent asks itself.
        #expect(settle() == ["%2"])
        // %3's notice waits for tmux or the interval; then it goes.
        asks.notified("%3")
        waits = []
        #expect(settle().isEmpty)
        // The agent goes on (the person answered in the terminal).
        records["%1"] = AgentReport(.working, app: "claude-code")
        records["%3"] = nil
        #expect(settle() == ["%1", "%3"])
        #expect(answers.given == ["%1": [.none], "%2": [.none], "%3": [.none]])
        // A blocked record of another kind is no permission to answer.
        _ = asks.open(token: "q", pane: "%4", id: "", reply: answers.reply("q"))
        asks.notified("q")
        records["%4"] = AgentReport(.blocked, kind: .question)
        #expect(settle() == ["q"])
    }

    @Test func alwaysAnswersOnlyAnAskThatOffersIt() {
        let asks = PermissionAsks()
        let answers = Answers()
        _ = asks.open(token: "a", pane: "%1", id: "", always: "Bash(npm test:*)", reply: answers.reply("a"))
        _ = asks.open(token: "b", pane: "%2", id: "", reply: answers.reply("b"))
        #expect(asks.always("a") == "Bash(npm test:*)")
        #expect(asks.always("b") == nil)
        #expect(asks.always("unknown") == nil)
        #expect(asks.answer("a", .always))
        #expect(asks.answer("b", .always))
        #expect(answers.given == ["a": [.always], "b": [.none]])
        #expect(asks.always("a") == nil)
    }

    @Test func theAlwaysNoticeNamesItsRule() {
        #expect(
            PermissionAsks.body("Allow Bash: npm test?\nIn an Elabrava tab.", always: "Bash(npm test:*)")
                == "Allow Bash: npm test?\nIn an Elabrava tab.\nAlways Allow keeps the rule \u{2068}Bash(npm test:*)\u{2069}.")
    }

    @Test func theNoticesActionsDecide() {
        #expect(PermissionAsks.decision(forAction: PermissionAsks.allowAction) == .allow)
        #expect(PermissionAsks.decision(forAction: PermissionAsks.alwaysAction) == .always)
        #expect(PermissionAsks.decision(forAction: PermissionAsks.denyAction) == .deny)
        #expect(PermissionAsks.decision(forAction: "com.apple.UNNotificationDefaultActionIdentifier") == .none)
        #expect(PermissionAsks.decision(forAction: "com.apple.UNNotificationDismissActionIdentifier") == .none)
    }

    @Test func aNoticesPlaceKeepsItsAsk() {
        let place = Agents.Place(tab: 4, pane: "%2", ask: "token-1")
        #expect(Agents.Place(userInfo: place.userInfo) == place)
        #expect(Agents.Place(userInfo: Agents.Place(tab: 4).userInfo)?.ask == nil)
    }

    @Test func theWatchSaysWhetherANoticeMayStillCome() {
        var watch = AgentStatusWatch()
        let blocked = AgentReport(.blocked, kind: .permission, app: "claude-code")
        // A pane's report in a tab in front waits for tmux.
        _ = watch.receive(blocked, pane: "%1", at: 0, inFront: nil, notify: true)
        #expect(watch.noticeWaits(pane: "%1", id: ""))
        #expect(watch.record(pane: "%1", id: "") == blocked)
        _ = watch.sighted(pane: "%1", seen: true, at: 0.5, notify: true)
        #expect(!watch.noticeWaits(pane: "%1", id: ""))
        // A blocked notice at 1, then another blocked one at 2 is held.
        _ = watch.receive(AgentReport(.blocked, kind: .permission, app: "a"), at: 1, inFront: false, notify: true)
        #expect(!watch.noticeWaits(pane: nil, id: ""))
        _ = watch.receive(AgentReport(.blocked, kind: .permission, app: "b"), pane: "%2", at: 2, inFront: false, notify: true)
        #expect(watch.noticeWaits(pane: "%2", id: ""))
        #expect(!watch.noticeWaits(pane: nil, id: ""))
        #expect(watch.record(pane: "%9", id: "") == nil)
    }
}
