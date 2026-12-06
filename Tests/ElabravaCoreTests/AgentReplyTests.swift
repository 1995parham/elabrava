import Foundation
import Testing

@testable import ElabravaCore

/// A reply to an agent's pane from the agents view
/// (`docs/specs/program-status.md`, What each app does, 7, and
/// `docs/specs/remote-program-status.md`): the arguments, the cleaning, a
/// real private tmux server and a fake ssh. The person's tmux is never used.
@Suite struct AgentReplyTests {
    @Test func theTextGoesLiterallyThenEnterInOneCall() {
        #expect(
            AgentReply.arguments(pane: "%3", text: "yes") == [
                "send-keys", "-t", "%3", "-l", "--", "yes", ";", "send-keys", "-t", "%3", "Enter",
            ])
        // A trailing semicolon stays text.
        #expect(AgentReply.arguments(pane: "%3", text: "ok;")?[5] == #"ok\;"#)
        for pane in ["3", "%", "%3a", "%3;", "main:1", "%۳"] { #expect(AgentReply.arguments(pane: pane, text: "yes") == nil) }
    }

    @Test func theTextIsOneLineWithoutControlCharacters() {
        #expect(AgentReply.cleaned("y\u{1b}[Ae\ts\n") == "y[Aes")
        #expect(AgentReply.cleaned("می\u{200C}خواهم") == "می\u{200C}خواهم")
        #expect(AgentReply.cleaned(" yes ") == " yes ")
        #expect(AgentReply.cleaned("a\u{85}b\u{7f}") == "ab")
        for refused in ["", "   ", "\n", "\u{7f}", " \t \r\n"] { #expect(AgentReply.cleaned(refused) == nil) }
    }

    @Test func aRepliedRecordIsMarkedUntilItChanges() {
        let blocked = Agents.Agent(tab: 1, tabTitle: "Main", pane: "%3", report: AgentReport(.blocked), since: 10)
        let own = Agents.Agent(tab: 1, tabTitle: "Main", report: AgentReport(.working), since: 5)
        #expect(AgentReply.key(own) == nil)
        let key = try! #require(AgentReply.key(blocked))
        let items = Agents.items([blocked, own], now: 20)
        #expect(
            AgentReply.marked(items, agents: [blocked, own], replies: [key: true]).map(\.shortcut) == ["answered", "15 s ago"])
        #expect(AgentReply.marked(items, agents: [blocked, own], replies: [key: false]).first?.shortcut == "not sent")
        var later = blocked
        later.since = 12
        #expect(AgentReply.key(later) != key)
        var asks = blocked
        asks.report.kind = .question
        #expect(AgentReply.key(asks) != key)
        asks = blocked
        asks.report.message = "Run the tests?"
        #expect(AgentReply.key(asks) != key)
        var there = blocked
        there.host = "death-star"
        #expect(AgentReply.key(there) != key)
        #expect(AgentReply.placeholder(blocked) == "Reply to Main %3…")
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServersPaneGetsTheTextWhole() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-reply"
        func run(_ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // `stty -echo`: only cat's own output is on the screen, a line for each Enter.
        _ = run(["new-session", "-d", "-s", "Main", "-x", "80", "-y", "10", "stty -echo; exec cat"])
        defer {
            _ = run(["kill-server"])
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        let pane = run(["display-message", "-p", "-t", "=Main:", "#{pane_id}"])
        let environment = ProcessInfo.processInfo.environment
        let texts = ["yes; -x 'q' $HOME", #"a\;"#, "-l", "Enter", "کار تمام شد;"]
        // The shell must have run stty before the first text comes.
        usleep(300_000)
        for text in texts {
            #expect(AgentReply.local(pane: pane, text: text, tmux: tmux, environment: environment, server: server))
        }
        let start = Date()
        var screen: [String] = []
        repeat {
            usleep(50_000)
            screen = run(["capture-pane", "-p", "-t", pane]).split(separator: "\n").map(String.init)
        } while screen.count < texts.count && Date().timeIntervalSince(start) < 10
        #expect(screen == texts)
        #expect(!AgentReply.local(pane: "%999", text: "yes", tmux: tmux, environment: environment, server: server))
        #expect(!AgentReply.local(pane: pane, text: "yes", tmux: tmux, environment: environment, server: server + "-none"))
    }

    @Test func aHostsPaneGetsTheTextOverItsSharedConnection() throws {
        let bin = try TmuxPickerTests.Folder()
        // The fake ssh checks the shared connection's options, then runs its
        // last argument as sshd would, with a fake login shell and a tmux
        // that writes each argument on a line of its own.
        try bin.write(
            "ssh",
            "#!/bin/sh\n[ \"$1 $2 $3 $4\" = '-o ControlMaster=no -o ControlPath=/s/%C' ] || exit 8\n"
                + "for a; do last=$a; done\nexec /bin/sh -c \"$last\"\n",
            executable: true)
        try bin.write("shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec /bin/sh -c \"$2\"\n", executable: true)
        try bin.write("tmux", "#!/bin/sh\nfor a; do echo \"$a\"; done > '\(bin.path)/sent'\n", executable: true)
        let environment = ["PATH": "\(bin.path):/usr/bin:/bin", "SHELL": bin.path + "/shell"]
        #expect(
            AgentReply.remote(
                pane: "%3", text: "it's ok;", host: "death-star", controlPath: "/s/%C", ssh: bin.path + "/ssh",
                environment: environment))
        let sent = try String(contentsOfFile: bin.path + "/sent", encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(
            sent == ["-u", "send-keys", "-t", "%3", "-l", "--", #"it's ok\;"#, ";", "send-keys", "-t", "%3", "Enter"])
        #expect(
            !AgentReply.remote(
                pane: "%3", text: "yes", host: "death-star", controlPath: "/s/%C", ssh: "/nonexistent/ssh", environment: [:]))
    }

    private func call(_ params: String) -> Control.Call? {
        try? Control.parse(#"{"id":1,"method":"reply","params":\#(params)}"#).get().call
    }

    @Test func ctlReplyNamesAPaneAndTakesTheCleanedText() throws {
        #expect(call(#"{"pane":"%3","text":"yes\n"}"#) == .reply(pane: "%3", host: nil, text: "yes"))
        #expect(
            call(#"{"pane":"%12","host":"death-star","text":"go \u001b[Aon"}"#)
                == .reply(pane: "%12", host: "death-star", text: "go [Aon"))
        #expect(call(#"{"pane":"%3","text":"yes"}"#)?.tab == nil)
        #expect(call(#"{"text":"yes"}"#) == nil)
        #expect(call(#"{"pane":"3","text":"yes"}"#) == nil)
        #expect(call(#"{"pane":"%3a","text":"yes"}"#) == nil)
        #expect(call(#"{"pane":"%3"}"#) == nil)
        #expect(call(#"{"pane":"%3","text":"  \n\t"}"#) == nil)
        #expect(call(#"{"pane":"%3","host":" ","text":"yes"}"#) == nil)
        #expect(call(#"{"pane":"%3","text":7}"#) == nil)
        // The command never takes $TMUX_PANE or $ELABRAVA_TAB for it, and keeps `42` as text.
        let line = try ControlCommand.request(
            ["reply", "pane=%4", "text=42"], environment: ["ELABRAVA_TAB": "3", "TMUX_PANE": "%7"]
        ).get()
        #expect(line.contains(#""pane":"%4""#) && line.contains(#""text":"42""#))
        #expect(!line.contains("%7") && !line.contains(#""tab""#))
    }
}
