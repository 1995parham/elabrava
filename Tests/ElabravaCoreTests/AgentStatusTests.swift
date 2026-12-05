import Foundation
import Testing

@testable import ElabravaCore

@Suite struct AgentStatusTests {
    /// OSC 7501 with `body`, ended with ST.
    private func osc(_ body: String) -> String { "\u{1b}]7501;\(body)\u{1b}\\" }

    private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    /// The reports a terminal gives for what a program writes.
    private func reports(_ text: String, settings: Settings = .standard) -> [AgentReport] {
        let terminal = Terminal(columns: 20, rows: 4, settings: settings)
        var reports: [AgentReport] = []
        terminal.onAgentStatus = { reports.append($0) }
        terminal.write(text)
        return reports
    }

    @Test func theTerminalReportsEachStateAndItsText() {
        #expect(reports(osc("state=working:app=cargo:progress=40")) == [AgentReport(.working, percent: 40, app: "cargo")])
        #expect(
            reports(osc("state=blocked:kind=permission:app=terraform:msg=\(base64("Apply?"))"))
                == [AgentReport(.blocked, kind: .permission, app: "terraform", message: "Apply?")])
        #expect(
            reports(osc("state=blocked:kind=question:id=a/b:title=\(base64("Plan"))"))
                == [AgentReport(.blocked, kind: .question, id: "a/b", title: "Plan")])
        #expect(reports(osc("state=blocked:kind=auth")) == [AgentReport(.blocked, kind: .auth)])
        #expect(reports(osc("state=done")) == [AgentReport(.done)])
        #expect(reports(osc("state=error")) == [AgentReport(.error)])
        #expect(reports(osc("state=idle")) == [AgentReport(.idle)])
        #expect(reports(osc("state=clear:id=a")) == [AgentReport(.clear, id: "a")])
        // Persian survives the base64.
        #expect(reports(osc("state=done:msg=\(base64("تمام شد"))")).first?.message == "تمام شد")
        // A report that fails the checks never comes.
        #expect(reports(osc("state=sleeping")).isEmpty)
        // A full reset clears every record.
        #expect(reports(osc("state=working") + "\u{1b}c").last == AgentReport(.clear))
    }

    @Test func theTerminalAnswersTheQueryOnlyWhenOn() {
        func answer(_ settings: Settings) -> String {
            let terminal = Terminal(columns: 20, rows: 4, settings: settings)
            var replies = Data()
            terminal.onReply = { replies.append($0) }
            terminal.write(osc("?"))
            return String(decoding: replies, as: UTF8.self)
        }
        #expect(answer(.standard).hasPrefix("\u{1b}]7501;?"))
        #expect(answer(.standard).contains("blocked"))
        var off = Settings.standard
        off.agentStatus.enabled = false
        #expect(answer(off).isEmpty)
        #expect(reports(osc("state=working"), settings: off).isEmpty)
    }

    @Test func theTextLosesInvisibleFormatting() {
        #expect(ProgramText.cleaned(" a\u{202E}b\u{200B}c\td ") == "abc d")
        // The zero-width non-joiner stays for Persian.
        #expect(ProgramText.cleaned("می\u{200C}خواهم") == "می\u{200C}خواهم")
        #expect(AgentReport(.done, title: "\u{2067}x\u{2069}").title == "x")
        // A kind goes only with blocked, a percent only in 0...100.
        #expect(AgentReport(.working, kind: .auth).kind == nil)
        #expect(AgentReport(.working, percent: 101).percent == nil)
    }

    @Test func eachReportReplacesItsRecord() throws {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.working, app: "agent", message: "one"), at: 1, inFront: true, notify: true)
        _ = watch.receive(AgentReport(.working), at: 2, inFront: true, notify: true)
        // A value the report leaves out is gone.
        #expect(watch.all == [AgentReport(.working)])
        #expect(try #require(watch.current).message.isEmpty)
    }

    @Test func aClearRemovesARecordAndItsChildren() {
        var watch = AgentStatusWatch()
        for id in ["", "build", "build/test", "builder", "deploy"] {
            _ = watch.receive(AgentReport(.working, id: id), at: 1, inFront: true, notify: true)
        }
        let cleared = watch.receive(AgentReport(.clear, id: "build"), at: 2, inFront: true, notify: true)
        #expect(cleared.changed)
        #expect(watch.all.map(\.id) == ["", "builder", "deploy"])
        let again = watch.receive(AgentReport(.clear, id: "build"), at: 3, inFront: true, notify: true)
        #expect(!again.changed)
        _ = watch.receive(AgentReport(.clear), at: 4, inFront: true, notify: true)
        #expect(watch.all.isEmpty)
        #expect(watch.current == nil)
        #expect(watch.json == .null)
    }

    @Test func aRecordTakesTheAppOfItsNearestAncestor() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.working, app: "deploy"), at: 1, inFront: true, notify: true)
        _ = watch.receive(AgentReport(.working, id: "us-east/db"), at: 2, inFront: true, notify: true)
        _ = watch.receive(AgentReport(.working, id: "eu-west", app: "terraform"), at: 3, inFront: true, notify: true)
        _ = watch.receive(AgentReport(.working, id: "eu-west/db"), at: 4, inFront: true, notify: true)
        #expect(watch.all.map(\.app) == ["deploy", "terraform", "terraform", "deploy"])
    }

    @Test func theTabShowsItsMostUrgentRecord() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.done, id: "a"), at: 1, inFront: true, notify: true)
        #expect(watch.current?.state == .done)
        _ = watch.receive(AgentReport(.working, id: "b"), at: 2, inFront: true, notify: true)
        #expect(watch.current?.state == .working)
        _ = watch.receive(AgentReport(.blocked, kind: .question, id: "c"), at: 3, inFront: true, notify: true)
        _ = watch.receive(AgentReport(.error, id: "d"), at: 4, inFront: true, notify: true)
        #expect(watch.current?.id == "c")
        // Among equals, the one updated last.
        _ = watch.receive(AgentReport(.blocked, kind: .auth, id: "e"), at: 5, inFront: true, notify: true)
        #expect(watch.current?.id == "e")
        #expect(watch.json["state"] == "blocked")
        #expect(watch.json["kind"] == "auth")
        #expect(watch.json["records"]?.array?.count == 5)
    }

    @Test func aPromptRemovesWhatRanAndShowingRemovesWhatEnded() {
        var watch = AgentStatusWatch()
        for (state, id) in [(AgentReport.State.idle, "a"), (.working, "b"), (.blocked, "c"), (.done, "d"), (.error, "e")] {
            _ = watch.receive(AgentReport(state, id: id), at: 1, inFront: true, notify: true)
        }
        #expect(watch.waitsToBeShown)
        let prompt = watch.promptStarted()
        #expect(prompt)
        #expect(watch.all.map(\.state) == [.done, .error])
        let secondPrompt = watch.promptStarted()
        #expect(!secondPrompt)
        let shown = watch.shown()
        #expect(shown)
        #expect(watch.all.isEmpty)
        #expect(!watch.waitsToBeShown)
        let shownAgain = watch.shown()
        #expect(!shownAgain)
    }

    @Test func theProgramsEndRemovesWhatRanButNotWhatEnded() {
        var watch = AgentStatusWatch()
        for (id, state) in [("i", AgentReport.State.idle), ("w", .working), ("b", .blocked), ("d", .done), ("e", .error)] {
            _ = watch.receive(AgentReport(state, id: id), at: 1, inFront: true, notify: true)
        }
        let ended = (watch.programEnded(), watch.all.map(\.id), watch.programEnded())
        #expect(ended == (true, ["d", "e", "i"], false))
    }

    @Test func theRecordsStayUnderTheLimit() {
        var watch = AgentStatusWatch()
        for index in 0...AgentStatusWatch.limit {
            _ = watch.receive(AgentReport(.working, id: "r\(index)"), at: 1, inFront: true, notify: true)
        }
        #expect(watch.all.count == AgentStatusWatch.limit)
        // The one updated longest ago went.
        #expect(!watch.all.contains { $0.id == "r0" })
        #expect(watch.all.contains { $0.id == "r1" })
    }

    @Test func blockedAndDoneNotifyOnceBehind() {
        var watch = AgentStatusWatch()
        let blocked = AgentReport(.blocked, kind: .permission, app: "agent", message: "Run tests?")
        // In front, or with notify off: no notice.
        #expect(watch.receive(blocked, at: 1, inFront: true, notify: true).notice == nil)
        #expect(watch.receive(AgentReport(.working), at: 2, inFront: false, notify: true).notice == nil)
        #expect(watch.receive(blocked, at: 3, inFront: false, notify: false).notice == nil)
        _ = watch.receive(AgentReport(.working), at: 4, inFront: false, notify: true)
        // Behind: the change notifies.
        #expect(watch.receive(blocked, at: 10, inFront: false, notify: true).notice?.report == blocked)
        // The same report again does not.
        #expect(watch.receive(blocked, at: 11, inFront: false, notify: true).notice == nil)
        // A new message does, but not within the interval.
        let other = AgentReport(.blocked, kind: .permission, app: "agent", message: "Push?")
        #expect(watch.receive(other, at: 12, inFront: false, notify: true).notice == nil)
        let done = AgentReport(.done, app: "agent")
        #expect(watch.receive(done, at: 30, inFront: false, notify: true).notice?.report == done)
        // Working, idle and error never notify.
        #expect(watch.receive(AgentReport(.error), at: 40, inFront: false, notify: true).notice == nil)
        #expect(watch.receive(AgentReport(.idle), at: 50, inFront: false, notify: true).notice == nil)
    }

    @Test func aNoticeNamesTheProgramAndTheTab() {
        let ask = AgentStatusWatch.Notice(
            report: AgentReport(.blocked, kind: .permission, app: "claude-code", message: "Edit main.swift?"))
        #expect(
            ask.text(tab: "~/src")
                == (
                    "\u{2068}claude-code\u{2069} asks for permission",
                    "Edit main.swift?\nIn the Elabrava tab “\u{2068}~/src\u{2069}”."
                ))
        let question = AgentStatusWatch.Notice(report: AgentReport(.blocked, kind: .question, app: "a", title: "Plan"))
        #expect(question.text(tab: "").title == "\u{2068}Plan\u{2069} asks a question")
        #expect(question.text(tab: "").body == "In an Elabrava tab.")
        #expect(
            AgentStatusWatch.Notice(report: AgentReport(.blocked, kind: .auth)).text(tab: "").title
                == "A program needs you to log in")
        #expect(AgentStatusWatch.Notice(report: AgentReport(.blocked)).text(tab: "").title == "A program needs you")
        #expect(
            AgentStatusWatch.Notice(report: AgentReport(.done, app: "cargo")).text(tab: "").title
                == "\u{2068}cargo\u{2069} is done")
        let long = AgentStatusWatch.Notice(report: AgentReport(.done, message: String(repeating: "a", count: 300)))
        #expect(long.text(tab: "t").body.hasPrefix(String(repeating: "a", count: 199) + "…\n"))
        // A right-to-left name keeps the line left to right: the first
        // strong letter outside the isolate is the "a" of "asks".
        let persian = AgentStatusWatch.Notice(report: AgentReport(.blocked, kind: .permission, title: "دستیار"))
        #expect(persian.text(tab: "").title == "\u{2068}دستیار\u{2069} asks for permission")
    }

    @Test func aDoneNoticeDoesNotHideABlockedOne() {
        var watch = AgentStatusWatch()
        let done = AgentReport(.done, id: "subtask", app: "agent")
        let blocked = AgentReport(.blocked, kind: .permission, app: "agent", message: "Push?")
        #expect(watch.receive(done, at: 0, inFront: false, notify: true).notice != nil)
        // Within the interval, a blocked record still notifies after a done one.
        #expect(watch.receive(blocked, at: 1, inFront: false, notify: true).notice?.report == blocked)
        // But not a second blocked one, nor a done one, within the interval.
        let other = AgentReport(.blocked, kind: .question, id: "b", app: "agent")
        #expect(watch.receive(other, at: 2, inFront: false, notify: true).notice == nil)
        #expect(watch.receive(AgentReport(.done, id: "c"), at: 3, inFront: false, notify: true).notice == nil)
        #expect(watch.receive(AgentReport(.done, id: "d"), at: 4.5, inFront: false, notify: true).notice != nil)
    }

    @Test func aHeldNoticeComesAtTheEndOfTheInterval() {
        var watch = AgentStatusWatch()
        let blocked = AgentReport(.blocked, kind: .permission, app: "agent", message: "Push?")
        let done = AgentReport(.done, app: "agent", message: "Pushed.")
        #expect(watch.receive(blocked, at: 10, inFront: false, notify: true).notice?.report == blocked)
        #expect(watch.heldUntil == nil)
        // A done 1 ms later is held, not dropped.
        #expect(watch.receive(done, at: 10.001, inFront: false, notify: true).notice == nil)
        #expect(watch.heldUntil == 13)
        // Not before the end.
        #expect(watch.releaseHeld(at: 12, inFront: false, notify: true) == nil)
        #expect(watch.heldUntil == 13)
        #expect(watch.releaseHeld(at: 13, inFront: false, notify: true)?.report == done)
        #expect(watch.heldUntil == nil)
        #expect(watch.releaseHeld(at: 20, inFront: false, notify: true) == nil)
    }

    @Test func aHeldNoticeTakesTheLatestStatusOrNone() {
        let blocked = AgentReport(.blocked, kind: .permission, app: "agent")
        let done = AgentReport(.done, app: "agent")
        let question = AgentReport(.blocked, kind: .question, app: "agent")
        // Several held changes give one notice, of the status at the end.
        var latest = AgentStatusWatch()
        _ = latest.receive(done, at: 0, inFront: false, notify: true)
        _ = latest.receive(AgentReport(.done, app: "agent", message: "a"), at: 1, inFront: false, notify: true)
        _ = latest.receive(AgentReport(.done, app: "agent", message: "b"), at: 2, inFront: false, notify: true)
        #expect(latest.releaseHeld(at: 3, inFront: false, notify: true)?.report.message == "b")
        // A status that no longer asks for a notice gives none.
        var working = AgentStatusWatch()
        _ = working.receive(blocked, at: 0, inFront: false, notify: true)
        _ = working.receive(done, at: 1, inFront: false, notify: true)
        _ = working.receive(AgentReport(.working, app: "agent"), at: 2, inFront: false, notify: true)
        #expect(working.releaseHeld(at: 3, inFront: false, notify: true) == nil)
        #expect(working.heldUntil == nil)
        // Nor what the last notice already said.
        var same = AgentStatusWatch()
        _ = same.receive(blocked, at: 0, inFront: false, notify: true)
        _ = same.receive(done, at: 1, inFront: false, notify: true)
        _ = same.receive(blocked, at: 2, inFront: false, notify: true)
        #expect(same.releaseHeld(at: 3, inFront: false, notify: true) == nil)
        // A blocked notice inside the interval moves its end.
        var moved = AgentStatusWatch()
        _ = moved.receive(done, at: 0, inFront: false, notify: true)
        _ = moved.receive(AgentReport(.done, app: "agent", message: "again"), at: 1, inFront: false, notify: true)
        #expect(moved.receive(question, at: 2, inFront: false, notify: true).notice?.report == question)
        #expect(moved.heldUntil == 5)
        #expect(moved.releaseHeld(at: 3, inFront: false, notify: true) == nil)
        #expect(moved.releaseHeld(at: 5, inFront: false, notify: true) == nil)
        // In front, with notify off, or after the tab was shown: none.
        for (inFront, notify, shown) in [(true, true, false), (false, false, false), (false, true, true)] {
            var watch = AgentStatusWatch()
            _ = watch.receive(blocked, at: 0, inFront: false, notify: true)
            _ = watch.receive(done, at: 1, inFront: false, notify: true)
            if shown { watch.shown() }
            #expect(watch.releaseHeld(at: 3, inFront: inFront, notify: notify) == nil)
            #expect(watch.heldUntil == nil)
        }
    }

    @Test func theTitleShowsTheMark() {
        #expect(AgentReport(.working).mark == "●")
        #expect(AgentReport(.done).mark == "✓")
        #expect(AgentReport(.error).mark == "❗")
        #expect(AgentReport(.idle).mark.isEmpty)
        #expect(AgentReport(.blocked).mark == "✋")
        #expect(AgentReport(.blocked, kind: .permission).mark == "✋")
        #expect(AgentReport(.blocked, kind: .question).mark == "❓")
        #expect(AgentReport(.blocked, kind: .auth).mark == "🔑")
        #expect(
            Tabs.title("vim", progress: ProgressReport(.set, percent: 5), bell: true, agent: AgentReport(.blocked))
                == "✋ 🔔 5% vim")
        #expect(Tabs.title("vim", progress: nil, bell: false, agent: AgentReport(.idle)) == "vim")
        #expect(Tabs.title("vim", progress: nil, bell: false, agent: nil) == "vim")
    }

    @Test func theSettingsTakeTheSection() {
        #expect(Settings.defaults.agentStatus == AgentStatusOptions(enabled: true, notify: true))
        let settings = Settings(config: ConfigFile(text: "[agent_status]\nenabled = false\nnotify = 3\n"))
        #expect(!settings.agentStatus.enabled)
        #expect(settings.agentStatus.notify)
        #expect(settings.refused == ["agent_status.notify"])
    }

    @Test func waitTakesAStatus() throws {
        let wait = try Control.parse(#"{"id":1,"method":"wait","params":{"tab":1,"status":"blocked"}}"#).get()
        #expect(wait.call == .wait(tab: 1, pattern: .status(.blocked), timeoutMilliseconds: Control.defaultWait))
        let none = try Control.parse(#"{"id":1,"method":"wait","params":{"tab":1,"status":"none"}}"#).get()
        #expect(none.call == .wait(tab: 1, pattern: .status(.clear), timeoutMilliseconds: Control.defaultWait))
        for bad in [#""status":"clear""#, #""status":"busy""#, #""status":"done","text":"a""#] {
            #expect(throws: Control.Response.self) {
                try Control.parse(#"{"id":1,"method":"wait","params":{"tab":1,\#(bad)}}"#).get()
            }
        }
        #expect(Control.Pattern.status(.done).matches([], status: AgentReport(.done)))
        #expect(!Control.Pattern.status(.done).matches(["done"], status: nil))
        #expect(Control.Pattern.status(.clear).matches([], status: nil))
        #expect(Control.Pattern.text("hola").matches(["hola"], status: AgentReport(.done)))
        let tab = Control.Tab(id: 1, title: "t", columns: 80, rows: 24, pid: nil)
        #expect(tab.json["status"] == .null)
    }
}
