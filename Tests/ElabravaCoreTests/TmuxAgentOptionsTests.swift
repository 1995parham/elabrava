import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// The record an agent's hook keeps in its tmux pane's options
/// (`@agent_*`), read with the panes, and how it joins the records that
/// come by reports.
@Suite struct TmuxAgentOptionsTests {
    private let separator = TmuxBindings.separator

    /// A `list-panes` line: the pane, its window, then the six options.
    private func line(_ pane: String, _ options: [String] = ["", "", "", "", "", ""]) -> String {
        ([pane, "Main", "2", "claude"] + options).joined(separator: separator)
    }

    // MARK: Reading

    @Test func theOptionsAreReadWithThePanes() {
        let panes = TmuxPaneSearch.panes([
            line("%1", ["blocked", "permission", "claude-code", "elabrava", "Edit main.swift?", "1700000000"]),
            line("%2", ["done", "", "claude-code", "پروژه", "می\u{200C}خواهم: کار تمام شد", "1700000100"]),
            line("%3"),
        ])
        #expect(panes.map(\.pane) == ["%1", "%2", "%3"])
        #expect(panes.map(\.window.title) == ["Main: 2 claude", "Main: 2 claude", "Main: 2 claude"])
        #expect(
            panes[0].agent
                == TmuxAgentOptions.Record(
                    report: AgentReport(
                        .blocked, kind: .permission, app: "claude-code", title: "elabrava", message: "Edit main.swift?"),
                    since: 1_700_000_000))
        // Persian text, a ZWNJ and a `:` in the message come through whole.
        #expect(panes[1].agent?.report.title == "پروژه")
        #expect(panes[1].agent?.report.message == "می\u{200C}خواهم: کار تمام شد")
        #expect(panes[1].agent?.since == 1_700_000_100)
        // Unset options are no record.
        #expect(panes[2].agent == nil)
    }

    @Test func aStateThatIsNoneOrNotKnownIsNoRecord() {
        let panes = TmuxPaneSearch.panes([
            line("%1", ["clear", "", "", "", "", "1"]), line("%2", ["sleeping", "", "", "", "", "1"]),
            line("%3", ["working", "permission", "", "", "a\tb ", "soon"]),
            line("%4", ["blocked", "password", "", "", "", "1"]),
        ])
        #expect(panes.map(\.agent?.report.state) == [nil, nil, .working, .blocked])
        // A kind goes with blocked only, and one tmux does not know is none;
        // the text is cleaned as a report's; a time that is no number is none.
        #expect(panes[2].agent?.report.kind == nil)
        #expect(panes[2].agent?.report.message == "a b")
        #expect(panes[2].agent?.since == nil)
        #expect(panes[3].agent?.report.kind == nil)
    }

    @Test func aLineWithTooFewOrTooManyFieldsIsLeftOut() {
        let old = ["%1", "Main", "2", "claude"].joined(separator: separator)
        let more = line("%2", ["done", "", "", "", "a", "1", "extra"])
        #expect(TmuxPaneSearch.panes([old, more, line("%3")]).map(\.pane) == ["%3"])
    }

    @Test func unixSecondsGoOnTheRecordsClock() {
        #expect(TmuxAgentOptions.uptime(since: 1000, unixNow: 1060.5, uptime: 500) == 439.5)
        // A time to come (a host's clock ahead) and no time are now.
        #expect(TmuxAgentOptions.uptime(since: 2000, unixNow: 1060, uptime: 500) == 500)
        #expect(TmuxAgentOptions.uptime(since: nil, unixNow: 1060, uptime: 500) == 500)
    }

    // MARK: The records

    private func option(_ report: AgentReport, _ since: Int) -> TmuxAgentOptions.Record {
        TmuxAgentOptions.Record(report: report, since: since)
    }

    @Test func optionsBecomeThePanesRecord() {
        var watch = AgentStatusWatch()
        let done = option(AgentReport(.done, app: "claude-code", title: "elabrava"), 90)
        let adopted = watch.adopt(["%3": (done, 40)])
        #expect(adopted)
        #expect(watch.entries == [AgentStatusWatch.Entry(report: done.report, pane: "%3", since: 40)])
        #expect(watch.current?.state == .done)
        // The same options again change nothing, and a seen record stays seen.
        let shown = watch.shown()
        #expect(shown)
        let again = watch.adopt(["%3": (done, 41)])
        #expect(!again)
        #expect(watch.entries.first?.seen == true)
        #expect(watch.entries.first?.since == 40)
        // New options are news again.
        let news = watch.adopt(["%3": (option(AgentReport(.working, app: "claude-code"), 95), 45)])
        #expect(news)
        #expect(watch.entries.map(\.seen) == [false])
        #expect(watch.entries.map(\.since) == [45])
    }

    @Test func aNewerReportWinsAndAnOlderOneIsReplaced() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.blocked, kind: .question), pane: "%3", at: 100, inFront: true, notify: false)
        _ = watch.receive(AgentReport(.working), pane: "%4", at: 50, inFront: true, notify: false)
        let options: [String: (record: TmuxAgentOptions.Record, since: TimeInterval)] = [
            "%3": (option(AgentReport(.working), 1), 100), "%4": (option(AgentReport(.done, message: "تمام شد"), 2), 90),
        ]
        let adopted = watch.adopt(options)
        #expect(adopted)
        // %3's report took its state at the options' time: it stays.
        #expect(watch.entries.map(\.report.state) == [.blocked, .done])
        #expect(watch.entries.map(\.since) == [100, 90])
        #expect(watch.entries[1].report.message == "تمام شد")
    }

    @Test func aRecordFromOptionsGoesWithThemAndOneFromAReportStays() {
        var watch = AgentStatusWatch()
        _ = watch.receive(AgentReport(.working), pane: "%1", at: 10, inFront: true, notify: false)
        _ = watch.adopt(["%2": (option(AgentReport(.idle), 1), 5), "%3": (option(AgentReport(.working), 1), 5)])
        #expect(watch.entries.map(\.pane) == ["%1", "%2", "%3"])
        // %2's options went: its record goes; %1's came by a report and stays.
        let pruned = watch.adopt(["%3": (option(AgentReport(.working), 1), 5)])
        #expect(pruned)
        #expect(watch.entries.map(\.pane) == ["%1", "%3"])
        // A report takes over a record that came from options; it stays
        // when the options go.
        _ = watch.receive(AgentReport(.done), pane: "%3", at: 20, inFront: true, notify: false)
        let released = watch.adopt([:])
        #expect(!released)
        #expect(watch.entries.map(\.pane) == ["%1", "%3"])
        // A record with an id is a sub-record, never an option's.
        _ = watch.receive(AgentReport(.working, id: "sub/explore"), pane: "%5", at: 30, inFront: true, notify: false)
        _ = watch.adopt(["%5": (option(AgentReport(.working), 1), 25)])
        #expect(watch.entries.filter { $0.pane == "%5" }.map(\.report.id) == ["", "sub/explore"])
    }

    // MARK: A real server

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServerGivesThePanesOptions() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-options"
        func run(_ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-u", "-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = run(["new-session", "-d", "-s", "کار", "-n", "claude", "exec cat"])
        defer {
            _ = run(["kill-server"])
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        _ = run(["split-window", "-d", "-t", "کار", "exec cat"])
        let ids = run(["list-panes", "-a", "-F", "#{pane_id}"]).split(separator: "\n").map(String.init)
        try #require(ids.count == 2)
        // As the hook sets them: on its own pane only.
        for (name, value) in [
            ("@agent_state", "blocked"), ("@agent_kind", "question"), ("@agent_app", "claude-code"),
            ("@agent_title", "پروژه"), ("@agent_msg", "می\u{200C}خواهم بدانم"), ("@agent_since", "1700000000"),
        ] {
            _ = run(["set-option", "-p", "-t", ids[0], name, value])
        }
        let panes = try #require(TmuxPaneSearch.panes(tmux: tmux, environment: [:], server: server))
        #expect(panes.map(\.pane) == ids)
        #expect(panes.first?.window.title == "کار: 0 claude")
        #expect(
            panes.first?.agent
                == TmuxAgentOptions.Record(
                    report: AgentReport(
                        .blocked, kind: .question, app: "claude-code", title: "پروژه", message: "می\u{200C}خواهم بدانم"),
                    since: 1_700_000_000))
        #expect(panes.last?.agent == nil)
        // Unset, the options are no record.
        _ = run(["set-option", "-p", "-u", "-t", ids[0], "@agent_state"])
        #expect(TmuxPaneSearch.panes(tmux: tmux, environment: [:], server: server)?.first?.agent == nil)
    }
}
